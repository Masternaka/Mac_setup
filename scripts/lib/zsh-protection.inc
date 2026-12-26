# ==============================================================================
# Bibliothèque : scripts/lib/zsh-protection.inc
# Objectif     : Protection avancée du fichier ~/.zshrc existant :
#                  - Détection fine (absent, lien, géré, personnalisé, modifié)
#                  - Détection statique (sans exécution) des outils courants
#                  - Comparaison sans fuite de secrets / jetons / clés API
#                  - Menu interactif (1. Conserver [défaut], 2. Comparer,
#                    3. Sauvegarder et remplacer, 4. Annuler)
#                  - Préservation absolue de ~/.zshrc.local
#                  - Aucune fusion automatique de code Zsh arbitraire
# Compatibilité: macOS Bash 3.2+, set -euo pipefail.
# ==============================================================================

ZSHRC_MARQUEUR="MAC_SETUP_MANAGED"

# Retourne l'état du fichier ~/.zshrc sans jamais l'exécuter :
#   absent | lien_casse | lien_symbolique | dossier | identique |
#   gere_modifie | personnalise
analyser_etat_zshrc() {
  local dest="$1"
  local src="$2"

  if [[ -L "$dest" ]]; then
    if [[ ! -e "$dest" ]]; then
      printf 'lien_casse'
    else
      printf 'lien_symbolique'
    fi
    return 0
  fi

  if [[ ! -e "$dest" ]]; then
    printf 'absent'
    return 0
  fi

  if [[ -d "$dest" ]]; then
    printf 'dossier'
    return 0
  fi

  if [[ -f "$src" ]] && cmp -s "$src" "$dest"; then
    printf 'identique'
    return 0
  fi

  if grep -q "$ZSHRC_MARQUEUR" "$dest" 2>/dev/null; then
    printf 'gere_modifie'
    return 0
  fi

  # Vérifier aussi dans la dernière sauvegarde connue si ce fichier correspond
  # à un déploiement précédent de Mac_setup (avant l'ajout du marqueur).
  if [[ -d "${BACKUP_ROOT:-$HOME/.mac-setup-backups}" ]]; then
    local dernier_manifest="" cand
    for cand in "${BACKUP_ROOT:-$HOME/.mac-setup-backups}"/shell-*; do
      if [[ -f "$cand/manifest.tsv" && ! -L "$cand" ]]; then
        dernier_manifest="$cand/manifest.tsv"
      fi
    done
    if [[ -n "$dernier_manifest" ]]; then
      local empreinte_actuelle
      empreinte_actuelle="$(empreinte "$dest" 2>/dev/null || echo '')"
      if [[ -n "$empreinte_actuelle" ]] && grep -Fq "$empreinte_actuelle" "$dernier_manifest" 2>/dev/null; then
        printf 'gere_modifie'
        return 0
      fi
    fi
  fi

  printf 'personnalise'
}

# Détecte les outils courants dans un fichier Zsh sans l'exécuter (grep statique).
# Remplit le tableau ZSHRC_OUTILS_DETECTES.
detecter_outils_zshrc() {
  local fichier="$1"
  ZSHRC_OUTILS_DETECTES=()

  if [[ ! -f "$fichier" || ! -r "$fichier" ]]; then
    return 0
  fi

  # Filtrer les commentaires pour éviter les faux positifs simples.
  local contenu_actif
  contenu_actif="$(grep -Ev '^[[:space:]]*#' "$fichier" 2>/dev/null || true)"

  if printf '%s\n' "$contenu_actif" | grep -Eiq '(NVM_DIR|nvm\.sh|\bnvm\b)'; then
    ZSHRC_OUTILS_DETECTES+=("NVM (Node Version Manager)")
  fi
  if printf '%s\n' "$contenu_actif" | grep -Eiq '(\bnode\b|\bnpm\b|\bpnpm\b|\byarn\b|\bfnm\b|\bvolta\b)'; then
    ZSHRC_OUTILS_DETECTES+=("Node.js / gestionnaire JS")
  fi
  if printf '%s\n' "$contenu_actif" | grep -Eiq '(PYENV_ROOT|\bpyenv\b)'; then
    ZSHRC_OUTILS_DETECTES+=("Pyenv")
  fi
  if printf '%s\n' "$contenu_actif" | grep -Eiq '(\bpython3?\b|VIRTUAL_ENV|pipx|poetry|\buv\b)'; then
    ZSHRC_OUTILS_DETECTES+=("Python")
  fi
  if printf '%s\n' "$contenu_actif" | grep -Eiq '(conda initialize|\bconda\b|miniconda|anaconda|mamba)'; then
    ZSHRC_OUTILS_DETECTES+=("Conda / Mamba")
  fi
  if printf '%s\n' "$contenu_actif" | grep -Eiq '(/opt/homebrew|/usr/local/bin/brew|brew shellenv)'; then
    ZSHRC_OUTILS_DETECTES+=("Homebrew")
  fi
  if printf '%s\n' "$contenu_actif" | grep -Eiq '(SDKMAN_DIR|sdkman-init\.sh)'; then
    ZSHRC_OUTILS_DETECTES+=("SDKMAN")
  fi
  if printf '%s\n' "$contenu_actif" | grep -Eiq '(ANDROID_HOME|ANDROID_SDK_ROOT|platform-tools)'; then
    ZSHRC_OUTILS_DETECTES+=("Android SDK")
  fi
  if printf '%s\n' "$contenu_actif" | grep -Eiq '(\.cargo/env|CARGO_HOME|\brustup\b)'; then
    ZSHRC_OUTILS_DETECTES+=("Cargo / Rust")
  fi
  if printf '%s\n' "$contenu_actif" | grep -Eiq '(GOPATH|GOROOT|/go/bin)'; then
    ZSHRC_OUTILS_DETECTES+=("Go")
  fi
  if printf '%s\n' "$contenu_actif" | grep -Eq '(^|[[:space:]])(export[[:space:]]+)?PATH='; then
    ZSHRC_OUTILS_DETECTES+=("Variables PATH personnalisées")
  fi
}

# Filtre les lignes potentiellement sensibles avant affichage d'une comparaison.
_filtrer_secrets_flux() {
  sed -E \
    -e 's/([A-Za-z0-9_]*(TOKEN|SECRET|PASSWORD|PASSWD|API_KEY|APIKEY|ACCESS_KEY|PRIVATE_KEY|AUTH|CREDENTIAL|BEARER)[A-Za-z0-9_]*[[:space:]]*=[[:space:]]*).*/\1[VALEUR MASQUÉE PAR SÉCURITÉ]/Ig' \
    -e 's/(ghp_|gho_|github_pat_|sk-[A-Za-z0-9_-]*|AIza)[A-Za-z0-9._-]+/[JETON MASQUÉ]/g'
}

# Affiche une comparaison diff sécurisée (secrets masqués, sans fichier temporaire persistant).
comparer_zshrc_securise() {
  local actuel="$1"
  local nouveau="$2"

  echo ""
  log_info "=== Comparaison sécurisée (~/.zshrc actuel vs config/zshrc) ==="
  log_info "Les valeurs ressemblant à des secrets, clés API ou jetons sont automatiquement masquées."
  echo ""

  if command -v diff >/dev/null 2>&1; then
    # Utilisation de substitution de processus en lecture seule (compatible Bash 3.2)
    diff -u \
      --label "~/.zshrc (actuel, secrets masqués)" \
      --label "config/zshrc (Mac_setup)" \
      <(_filtrer_secrets_flux < "$actuel") \
      <(_filtrer_secrets_flux < "$nouveau") || true
  else
    log_warn "Commande 'diff' absente ; impossible d'afficher les différences."
  fi
  echo ""
}

# Décide de l'action pour ~/.zshrc :
# Retourne via la variable globale ZSHRC_DECISION :
#   "remplacer" | "conserver" | "annuler"
decider_action_zshrc() {
  local dest="$1"
  local src="$2"
  local politique="${3:-demander}" # demander | conserver | remplacer

  ZSHRC_DECISION="remplacer"

  local etat
  etat="$(analyser_etat_zshrc "$dest" "$src")"

  case "$etat" in
    absent)
      log_info "~/.zshrc absent : déploiement de la configuration Mac_setup prévu."
      ZSHRC_DECISION="remplacer"
      return 0
      ;;
    identique)
      log_ok "~/.zshrc est déjà identique à la configuration Mac_setup."
      ZSHRC_DECISION="remplacer"
      return 0
      ;;
    dossier)
      arreter "~/.zshrc est un dossier (un fichier est attendu)."
      ;;
  esac

  # Fichier existant différent (personnalisé, géré mais modifié, ou lien symbolique)
  case "$etat" in
    lien_symbolique)
      log_warn "~/.zshrc est un lien symbolique vers : $(readlink -- "$dest" 2>/dev/null || echo 'inconnu')"
      ;;
    lien_casse)
      log_warn "~/.zshrc est un lien symbolique cassé."
      ;;
    gere_modifie)
      log_warn "~/.zshrc semble géré par Mac_setup mais a été modifié depuis le dernier déploiement."
      ;;
    personnalise)
      log_warn "Une configuration ~/.zshrc personnalisée a été détectée."
      ;;
  esac

  # Détecter les outils courants sans exécuter le fichier
  if [[ -f "$dest" ]]; then
    detecter_outils_zshrc "$dest"
    local nb_outils="${#ZSHRC_OUTILS_DETECTES[@]}"
    if [[ "$nb_outils" -gt 0 ]]; then
      log_warn "Outils / réglages détectés dans ton ~/.zshrc actuel (à migrer dans ~/.zshrc.local si tu remplaces) :"
      local i
      for ((i = 0; i < nb_outils; i++)); do
        printf '    - %s\n' "${ZSHRC_OUTILS_DETECTES[i]}"
      done
    fi
  fi

  if [[ -f "$HOME/.zshrc.local" ]]; then
    log_ok "~/.zshrc.local détecté : il sera intégralement préservé et chargé automatiquement."
  else
    log_info "Astuce : tes réglages personnels peuvent être placés dans ~/.zshrc.local (jamais écrasé)."
  fi

  # Politique non interactive explicite
  if [[ "$politique" == "conserver" ]]; then
    log_info "Politique active : conservation du ~/.zshrc actuel."
    ZSHRC_DECISION="conserver"
    return 0
  elif [[ "$politique" == "remplacer" ]]; then
    log_info "Politique active : sauvegarde puis remplacement de ~/.zshrc."
    ZSHRC_DECISION="remplacer"
    return 0
  fi

  # En mode simulation ou non interactif : comportement le plus prudent (conserver)
  if [[ "${DRY_RUN:-1}" -eq 1 ]]; then
    log_info "[SIMULATION] En mode --apply interactif, tu pourras choisir : 1) Conserver (défaut), 2) Comparer, 3) Sauvegarder et remplacer, 4) Annuler."
    log_info "[SIMULATION] Par prudence, la simulation considère le choix par défaut (conserver ~/.zshrc)."
    ZSHRC_DECISION="conserver"
    return 0
  fi

  if [[ ! -t 0 ]]; then
    log_warn "Entrée non interactive détectée : conservation du ~/.zshrc actuel par sécurité."
    ZSHRC_DECISION="conserver"
    return 0
  fi

  # Menu interactif (choix par défaut = 1 : conserver)
  local choix
  while true; do
    echo ""
    printf '  Que souhaites-tu faire avec ton ~/.zshrc existant ?\n'
    printf '    1. Conserver la configuration actuelle (défaut)\n'
    printf '    2. Comparer les configurations (secrets masqués)\n'
    printf '    3. Sauvegarder et remplacer la configuration\n'
    printf '    4. Annuler toute l’opération\n'
    echo ""
    if ! choix="$(lire_reponse '  Ton choix [1] : ')"; then
      log_warn "Fin d'entrée détectée : conservation de ~/.zshrc par sécurité."
      ZSHRC_DECISION="conserver"
      return 0
    fi
    case "${choix:-1}" in
      1)
        log_ok "Configuration ~/.zshrc actuelle conservée."
        ZSHRC_DECISION="conserver"
        return 0
        ;;
      2)
        if [[ -f "$dest" ]]; then
          comparer_zshrc_securise "$dest" "$src"
        else
          log_warn "Comparaison impossible : $dest n'est pas un fichier régulier lisible."
        fi
        ;;
      3)
        log_info "Sauvegarde horodatée puis remplacement de ~/.zshrc sélectionné."
        ZSHRC_DECISION="remplacer"
        return 0
        ;;
      4)
        log_warn "Opération annulée par l'utilisateur."
        ZSHRC_DECISION="annuler"
        return 0
        ;;
      *)
        log_warn "Choix invalide : $choix (choisis 1, 2, 3 ou 4)."
        ;;
    esac
  done
}
