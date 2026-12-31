# ==============================================================================
# Bibliothèque : scripts/lib/diagnostic.inc
# Objectif     : Diagnostic complet et centralisé (--status / --check) avant
#                toute modification réelle. Strictement en lecture seule.
# Compatibilité: macOS Bash 3.2+, set -euo pipefail.
# ==============================================================================

DIAG_CRITIQUE=0
DIAG_AVERTISSEMENTS=0
DIAG_PARENTS_SIGNALES=""

_diag_ok() {
  log_ok "$*"
}

_diag_info() {
  log_info "$*"
}

_diag_warn() {
  DIAG_AVERTISSEMENTS=$((DIAG_AVERTISSEMENTS + 1))
  log_warn "$*"
}

_diag_err() {
  DIAG_CRITIQUE=$((DIAG_CRITIQUE + 1))
  log_error "$*"
}

# Retourne l'architecture lisible (Apple Silicon ou Intel).
detecter_architecture() {
  local arch
  arch="$(uname -m 2>/dev/null || echo 'inconnu')"
  case "$arch" in
    arm64) printf 'Apple Silicon (arm64)' ;;
    x86_64) printf 'Intel (x86_64)' ;;
    *) printf '%s' "$arch" ;;
  esac
}

# Retourne la version de macOS.
detecter_macos() {
  if command -v sw_vers >/dev/null 2>&1; then
    local ver build
    ver="$(sw_vers -productVersion 2>/dev/null || echo 'inconnu')"
    build="$(sw_vers -buildVersion 2>/dev/null || echo '')"
    if [[ -n "$build" ]]; then
      printf 'macOS %s (%s)' "$ver" "$build"
    else
      printf 'macOS %s' "$ver"
    fi
  else
    printf '%s (non-macOS)' "$(uname -s 2>/dev/null || echo 'inconnu')"
  fi
}

# Vérifie l'espace disque disponible sur le volume de $HOME (en Mo).
verifier_espace_disque() {
  local min_mo="${1:-500}"
  local dispo_ko=""
  if command -v df >/dev/null 2>&1; then
    dispo_ko="$(df -k "$HOME" 2>/dev/null | awk 'NR==2 {print $4}')"
  fi
  if [[ -z "$dispo_ko" || ! "$dispo_ko" =~ ^[0-9]+$ ]]; then
    _diag_warn "Impossible de déterminer l'espace disque disponible sur $HOME."
    return 0
  fi
  local dispo_mo
  dispo_mo=$((dispo_ko / 1024))
  if [[ "$dispo_mo" -lt "$min_mo" ]]; then
    _diag_err "Espace disque faible sur $HOME : ${dispo_mo} Mo disponibles (recommandé : >= ${min_mo} Mo)."
  else
    _diag_ok "Espace disque disponible : ${dispo_mo} Mo sur le volume de $HOME"
  fi
}

# Vérifie toute la chaîne des dossiers parents d'un chemin (et la cible elle-même
# si type_cible=dossier) sans jamais rien créer.
# Signale une erreur critique pour tout parent (ou dossier cible) lié ou non-dossier.
# S'arrête à $HOME lorsque le chemin se trouve sous $HOME (évite les faux positifs
# liés aux liens système macOS comme /tmp -> /private/tmp ou /var -> /private/var).
# Usage : verifier_chaine_parents <chemin> <etiquette> [dossier|fichier]
verifier_chaine_parents() {
  local courant="$1" etiquette="$2" raison
  if [[ "${3:-dossier}" == fichier ]]; then
    courant="$(dirname -- "$courant")"
  fi
  while [[ "$courant" != "${HOME%/}" && "$courant" != / && "$courant" != . ]]; do
    if [[ -L "$courant" || ( -e "$courant" && ! -d "$courant" ) ]]; then
      if ! contient_element "$DIAG_PARENTS_SIGNALES" "$courant"; then
        DIAG_PARENTS_SIGNALES+=$'\n'"$courant"
        raison="un dossier est attendu"
        if [[ -L "$courant" ]]; then
          raison="lien symbolique refusé"
        fi
        _diag_err "$etiquette : $raison ($courant)"
      fi
      return 1
    fi
    courant="$(dirname -- "$courant")"
  done
  return 0
}

# Vérifie si un dossier parent ou cible est accessible en écriture sans rien créer,
# après contrôle de toute la chaîne de parents.
# Usage : verifier_acces_ecriture_potentiel <chemin> <etiquette> [dossier|fichier]
verifier_acces_ecriture_potentiel() {
  local chemin="$1"
  local etiquette="$2"
  local type_cible="${3:-dossier}"
  local courant="$chemin"

  if ! verifier_chaine_parents "$chemin" "$etiquette" "$type_cible"; then
    return 1
  fi

  if [[ "$type_cible" == "fichier" ]]; then
    courant="$(dirname -- "$chemin")"
  fi

  while [[ "$courant" != "/" && "$courant" != "." && ! -e "$courant" ]]; do
    courant="$(dirname -- "$courant")"
  done

  if [[ "$type_cible" == "fichier" && -L "$chemin" ]]; then
    _diag_warn "$etiquette est un lien symbolique : $chemin"
  fi

  if [[ ! -d "$courant" ]]; then
    _diag_err "$etiquette : parent non-dossier ($courant)"
    return 1
  fi

  if [[ ! -w "$courant" ]]; then
    _diag_err "Permission d'écriture insuffisante pour $etiquette (vérifié sur : $courant)"
    return 1
  fi
  return 0
}

# Inspecte /Applications et ~/Applications (racines surchargeables) pour les
# casks des trois Brewfiles afin de signaler les applications présentes hors Homebrew.
verifier_apps_hors_brew() {
  local casks_brew=""

  if [[ "${BREW_DISPONIBLE:-0}" -eq 1 ]]; then
    if ! casks_brew="$(brew list --cask -1 2>/dev/null)"; then
      _diag_warn "Impossible de lire les casks Homebrew installés ; détection des applications hors Homebrew non vérifiable."
      return 0
    fi
  fi

  local bf cask chemin_app casks_vus=""
  for bf in "Brewfile" "Brewfile.ia" "Brewfile.apps"; do
    if [[ ! -f "$CONFIG_DIR/$bf" || -L "$CONFIG_DIR/$bf" ]]; then
      continue
    fi
    if ! lire_brewfile "$CONFIG_DIR/$bf"; then
      continue
    fi
    if [[ "${#BREW_CASKS[@]}" -eq 0 ]]; then
      continue
    fi
    for cask in "${BREW_CASKS[@]}"; do
      if contient_element "$casks_vus" "$cask"; then
        continue
      fi
      casks_vus="${casks_vus}"$'\n'"$cask"
      if contient_element "$casks_brew" "$cask"; then
        continue
      fi
      if chemin_app="$(detecter_app_hors_brew "$cask")"; then
        _diag_warn "Application présente hors Homebrew ($cask) : $chemin_app"
      fi
    done
  done
}

# Vérifie les installations partielles précédentes (dossiers temporaires orphelins,
# plugins incomplets, sauvegardes sans sceau).
verifier_installations_partielles() {
  local trouve=0
  local tmp_orphan

  for tmp_orphan in "$HOME"/.zshrc.mac-setup-* "$HOME/.config"/*.mac-setup-* "$HOME/.config/ghostty"/*.mac-setup-* "$HOME/.config/yazi"/*.mac-setup-* "$HOME/.config/bat"/*.mac-setup-*; do
    if [[ -e "$tmp_orphan" ]]; then
      _diag_warn "Reste temporaire d'une opération interrompue : $tmp_orphan"
      trouve=1
    fi
  done

  if [[ -d "$BACKUP_ROOT" && ! -L "$BACKUP_ROOT" ]]; then
    local bdir
    for bdir in "$BACKUP_ROOT"/shell-*; do
      if [[ -d "$bdir" && ! -L "$bdir" ]]; then
        if [[ ! -f "$bdir/manifest.tsv" ]]; then
          _diag_warn "Sauvegarde incomplète (manifest.tsv absent) : $bdir"
          trouve=1
        elif [[ ! -f "$bdir/manifest.sha256" ]]; then
          local entete=""
          IFS= read -r entete < "$bdir/manifest.tsv" || true
          if [[ "$entete" != $'etat\trelatif\tdestination' ]]; then
            _diag_warn "Sauvegarde incomplète (manifest.sha256 absent) : $bdir"
            trouve=1
          fi
        fi
      fi
    done
  fi

  if [[ "$trouve" -eq 0 ]]; then
    _diag_ok "Aucune installation partielle ni reste temporaire détecté"
  fi
}

# Le chemin de secours reste limité au processus et à ses enfants.
trouver_homebrew() {
  local candidat
  if command -v brew 2>/dev/null; then
    return 0
  fi
  [[ "$(uname -s)" == Darwin ]] || return 1
  if [[ "$(uname -m)" == arm64 ]]; then
    set -- /opt/homebrew/bin/brew /usr/local/bin/brew
  else
    set -- /usr/local/bin/brew /opt/homebrew/bin/brew
  fi
  for candidat in "$@"; do
    if [[ -f "$candidat" && -x "$candidat" ]]; then
      printf '%s' "$candidat"
      return 0
    fi
  done
  return 1
}

# Seule la prévisualisation du plan accepte des dépendances manquantes.
_signaler_prerequis() {
  PREREQUIS_MANQUANTS=$((PREREQUIS_MANQUANTS + 1))
  if [[ "$1" == plan ]]; then
    _diag_warn "$2"
  else
    _diag_err "$2"
  fi
}

verifier_prerequis_logiciels() {
  local besoin_brew="$1" besoin_git="$2" mode="${3:-strict}"
  local outils=1 dev="" chemin="" prefixe="" version="" git_bin=""
  PREREQUIS_MANQUANTS=0
  BREW_DISPONIBLE=0
  GIT_DISPONIBLE=0

  if [[ "$(uname -s)" == Darwin ]]; then
    if dev="$(xcode-select -p 2>/dev/null)" && [[ "$dev" == /* ]] &&
       [[ -x "$dev/usr/bin/clang" || -x "$dev/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang" ]]; then
      _diag_ok "Outils Apple (Command Line Tools ou Xcode) : $dev"
    else
      outils=0
      if [[ "$besoin_brew" -eq 1 ]]; then
        _signaler_prerequis "$mode" "Outils Apple absents ou sélection de développement invalide."
      else
        _diag_info "Outils Apple non détectés."
      fi
    fi
  fi

  if chemin="$(trouver_homebrew)"; then
    if prefixe="$("$chemin" --prefix 2>/dev/null)" && [[ "$prefixe" == /* ]]; then
      if ! command -v brew >/dev/null 2>&1; then
        PATH="$PATH:${chemin%/*}"
        _diag_info "Homebrew hors du PATH : $chemin ajouté pour cette exécution uniquement."
      fi
      BREW_DISPONIBLE=1
      _diag_ok "Homebrew : $chemin (préfixe : $prefixe)"
      if [[ "$(uname -m)" == arm64 && "$prefixe" == /usr/local ]]; then
        _diag_warn "Homebrew sous /usr/local sur Apple Silicon. Vérifie si Rosetta est nécessaire."
      fi
    elif [[ "$besoin_brew" -eq 1 ]]; then
      _signaler_prerequis "$mode" "Homebrew trouvé mais préfixe illisible : $chemin."
    fi
  elif [[ "$besoin_brew" -eq 1 ]]; then
    _signaler_prerequis "$mode" "Homebrew introuvable dans le PATH et les emplacements habituels."
  fi

  # Éviter de lancer le relais Apple sans outils, même en lecture seule.
  if git_bin="$(command -v git)" && [[ "$git_bin" != /usr/bin/git || "$outils" -eq 1 ]] &&
     version="$(git --version 2>/dev/null)" && [[ "$version" == "git version "[0-9]* ]]; then
    GIT_DISPONIBLE=1
    _diag_ok "Git opérationnel : $git_bin ($version)"
  elif [[ "$besoin_git" -eq 1 ]]; then
    _signaler_prerequis "$mode" "Git indisponible ou version invalide (${git_bin:-absent du PATH})."
  fi
  OUTILS_APPLE_DISPONIBLES="$outils"
}

afficher_bilan_prerequis() {
  local besoin_brew="$1" besoin_git="$2" outils="$OUTILS_APPLE_DISPONIBLES"
  if [[ "$PREREQUIS_MANQUANTS" -eq 0 ]]; then
    _diag_ok "Prérequis logiciels de la sélection satisfaits."
    return 0
  fi
  _diag_info "Avant application, corrige les prérequis sur le Mac cible :"
  if [[ "$outils" -eq 0 ]]; then
    _diag_info "• Vérifie xcode-select -p. Si les outils manquent, lance manuellement xcode-select --install."
  fi
  if [[ "$besoin_git" -eq 1 && "$GIT_DISPONIBLE" -eq 0 ]]; then
    _diag_info "• Vérifie que git --version affiche une version après installation des outils Apple."
  fi
  if [[ "$besoin_brew" -eq 1 && "$BREW_DISPONIBLE" -eq 0 ]]; then
    _diag_info "• Vérifie le PATH et brew --prefix. Si Homebrew est absent, suis https://brew.sh/."
  fi
  if [[ "$outils" -eq 0 || ( "$besoin_brew" -eq 1 && "$BREW_DISPONIBLE" -eq 0 ) ]]; then
    _diag_info "Sur un Mac vierge, utilise le choix 15 de bash mac-setup.sh pour simuler la préparation."
  fi
  _diag_info "Relance le diagnostic après correction."
}

# Détecte la clé TOML racine "$schema" (refusée par Yazi ; utiliser #:schema <URL>).
# Contrôle statique ciblé en lecture seule, sans prétendre valider toute la syntaxe Yazi.
# Affiche le numéro de ligne et retourne 0 si détectée, retourne 1 sinon.
detecter_cle_racine_schema_yazi() {
  local fichier="$1"
  local ligne="" num_ligne=0
  local motif_section='^[[:space:]]*\['
  # SC2016 intentionnel : $schema doit rester littéral dans l'expression régulière.
  # shellcheck disable=SC2016
  local motif_schema='^[[:space:]]*["'\'']?\$schema["'\'']?[[:space:]]*='

  [[ -f "$fichier" && -r "$fichier" ]] || return 1

  while IFS= read -r ligne || [[ -n "$ligne" ]]; do
    num_ligne=$((num_ligne + 1))
    ligne="${ligne%$'\r'}"
    if [[ "$ligne" =~ $motif_section ]]; then
      break
    fi
    if [[ "$ligne" =~ $motif_schema ]]; then
      printf '%s' "$num_ligne"
      return 0
    fi
  done < "$fichier"

  return 1
}

# Diagnostic complet (lecture seule).
# Arguments optionnels :
#   $1 : besoin_brew (1 ou 0, défaut 1)
#   $2 : besoin_git  (1 ou 0, défaut 1)
#   $3 : besoin_configs (1 ou 0, défaut 1)
#   $4 : strict (défaut) ou plan (simulation uniquement)
executer_diagnostic_complet() {
  local besoin_brew="${1:-1}"
  local besoin_git="${2:-1}"
  local besoin_configs="${3:-1}"
  local besoin_yazi="${DO_YAZI_FLAVORS:-$besoin_git}"

  DIAG_CRITIQUE=0
  DIAG_AVERTISSEMENTS=0
  DIAG_PARENTS_SIGNALES=""

  log_info "=== Diagnostic complet du système (lecture seule) ==="

  # 1. Système et environnement
  _diag_info "Système      : $(detecter_macos)"
  _diag_info "Architecture : $(detecter_architecture)"
  _diag_info "Bash utilisé : ${BASH_VERSION:-inconnu}"

  if [[ "$(uname -s 2>/dev/null || echo '')" != "Darwin" ]]; then
    _diag_warn "Système non-macOS détecté : certains comportements (Ghostty, stat, mv -h) sont spécifiques à macOS."
  fi

  # Shell de connexion (ne jamais modifier automatiquement)
  local login_shell="${SHELL:-inconnu}"
  if [[ "$login_shell" == */zsh ]]; then
    _diag_ok "Shell de connexion : $login_shell"
  else
    _diag_warn "Shell de connexion actuel : $login_shell (Zsh recommandé ; non modifié automatiquement)"
  fi

  if command -v zsh >/dev/null 2>&1; then
    _diag_ok "Zsh disponible : $(command -v zsh) ($(zsh --version 2>/dev/null || echo 'version inconnue'))"
  else
    _diag_err "Zsh est absent du PATH."
  fi

  # 2. Variable HOME et permissions de base
  if [[ -z "${HOME:-}" || "$HOME" != /* || "$HOME" == / || ! -d "$HOME" || "$HOME" == *$'\t'* || "$HOME" == *$'\n'* ]]; then
    _diag_err "Variable HOME invalide : ${HOME:-<vide>}"
  else
    _diag_ok "Dossier utilisateur valide : $HOME"
  fi

  # 3. Outils système indispensables
  local outil
  for outil in shasum readlink cp mkdir mv rmdir unlink dirname stat; do
    if ! command -v "$outil" >/dev/null 2>&1; then
      _diag_err "Outil système requis manquant : $outil"
    fi
  done

  # 4 et 5. Résoudre Homebrew avant de vérifier les commandes du profil.
  verifier_prerequis_logiciels "$besoin_brew" "$besoin_git" "${4:-strict}"

  # 6. Commandes CLI du projet (informatif)
  local cmd
  for cmd in starship zoxide fzf eza bat rg fd delta lazygit tldr yazi ya jq pdftoppm 7zz ffmpeg magick; do
    if command -v "$cmd" >/dev/null 2>&1; then
      _diag_ok "Outil CLI présent   : $cmd ($(command -v "$cmd"))"
    else
      _diag_info "Outil CLI absent    : $cmd"
    fi
  done

  # 7. Fichiers sources du projet
  if [[ "$besoin_configs" -eq 1 ]]; then
    local entree src comp ligne_schema sources_valides=1
    for entree in "${CONFIG_FILES_INVENTAIRE[@]}"; do
      IFS='|' read -r src _ comp <<< "$entree"
      if [[ ! -f "$CONFIG_DIR/$src" || -L "$CONFIG_DIR/$src" || ! -r "$CONFIG_DIR/$src" ]]; then
        sources_valides=0
        _diag_err "Fichier source manquant, illisible ou lien invalide dans le projet : $CONFIG_DIR/$src"
      elif [[ "$comp" == "yazi" ]] && ligne_schema="$(detecter_cle_racine_schema_yazi "$CONFIG_DIR/$src")"; then
        _diag_err "Clé racine \"\$schema\" détectée dans la source Yazi $CONFIG_DIR/$src (ligne $ligne_schema) : rejetée par Yazi ; remplacer par la directive commentaire '#:schema <URL>'."
        sources_valides=0
      fi
    done
    if [[ "$sources_valides" -eq 1 ]]; then
      _diag_ok "Fichiers sources du projet vérifiés dans $CONFIG_DIR"
      _diag_ok "Contrôle ciblé Yazi (absence de clé racine \"\$schema\" dans les 3 sources TOML) : OK"
    fi
  fi

  if [[ "$besoin_brew" -eq 1 ]]; then
    local bf
    for bf in "Brewfile" "Brewfile.ia" "Brewfile.apps"; do
      if [[ -f "$CONFIG_DIR/$bf" && ! -L "$CONFIG_DIR/$bf" ]]; then
        _diag_ok "Inventaire Homebrew présent : $CONFIG_DIR/$bf"
      else
        _diag_warn "Inventaire Homebrew absent : $CONFIG_DIR/$bf"
      fi
    done
    verifier_apps_hors_brew
  fi

  # 8. Dossiers de destination, permissions et chaînes de parents
  verifier_acces_ecriture_potentiel "$BACKUP_ROOT" "Dossier de sauvegardes ($BACKUP_ROOT)" "dossier" || true

  if [[ "$besoin_configs" -eq 1 || "$besoin_yazi" -eq 1 ]]; then
    verifier_acces_ecriture_potentiel "$HOME/.config" "Dossier ~/.config" "dossier" || true
  fi

  # 9. État des dépôts Git (Oh My Zsh + plugins)
  local g_entree g_nom g_type g_sent g_dir
  for g_entree in "${GIT_REPOS_INVENTAIRE[@]}"; do
    IFS='|' read -r g_nom _ g_type _ g_sent <<< "$g_entree"
    g_dir="$(resoudre_chemin_repo "$g_nom" "$g_type")"
    if [[ "$besoin_git" -eq 1 ]]; then
      verifier_acces_ecriture_potentiel "$g_dir" "Dépôt Git $g_nom ($g_dir)" "dossier" || true
    fi
    if [[ -f "$g_dir/$g_sent" ]]; then
      if [[ -d "$g_dir/.git" ]]; then
        _diag_ok "Dépôt Git présent   : $g_nom ($g_dir)"
      else
        _diag_warn "Dossier $g_nom présent sans dépôt .git : $g_dir"
      fi
    elif [[ -d "$g_dir" ]]; then
      _diag_warn "Dossier $g_nom incomplet ($g_sent absent) : $g_dir"
    else
      _diag_info "Dépôt Git absent    : $g_nom"
    fi
  done

  # 10. Flavors Yazi
  local fl fdir
  for fl in "${YAZI_FLAVORS_INVENTAIRE[@]}"; do
    fdir="$YAZI_FLAVORS_DIR/$fl.yazi"
    if [[ "$besoin_yazi" -eq 1 ]]; then
      verifier_acces_ecriture_potentiel "$fdir" "Flavor Yazi $fl ($fdir)" "dossier" || true
    fi
    if [[ -f "$fdir/flavor.toml" ]]; then
      _diag_ok "Flavor Yazi présent : $fl"
    elif [[ -d "$fdir" ]]; then
      _diag_warn "Flavor Yazi incomplet : $fdir"
    else
      _diag_info "Flavor Yazi absent  : $fl"
    fi
  done

  # 11. Conflits et état des fichiers de configuration
  if [[ "$besoin_configs" -eq 1 ]]; then
    local c_entree c_src c_rel c_comp c_dest c_ligne_schema
    for c_entree in "${CONFIG_FILES_INVENTAIRE[@]}"; do
      IFS='|' read -r c_src c_rel c_comp <<< "$c_entree"
      c_dest="$HOME/$c_rel"
      verifier_acces_ecriture_potentiel "$c_dest" "Destination $c_dest" "fichier" || true
      if [[ -L "$c_dest" ]]; then
        if [[ ! -e "$c_dest" ]]; then
          _diag_warn "Lien cassé          : $c_dest"
        else
          _diag_warn "Lien symbolique     : $c_dest -> $(readlink -- "$c_dest" 2>/dev/null || echo '?')"
        fi
      elif [[ ! -e "$c_dest" ]]; then
        _diag_info "Config absente      : $c_dest"
      elif [[ -d "$c_dest" ]]; then
        _diag_err "Dossier inattendu à la place d'un fichier : $c_dest"
      elif [[ -f "$CONFIG_DIR/$c_src" ]] && cmp -s "$CONFIG_DIR/$c_src" "$c_dest"; then
        _diag_ok "Config identique    : $c_dest"
      else
        if [[ "$c_rel" == ".zshrc" ]] && declare -F analyser_etat_zshrc >/dev/null 2>&1; then
          local z_etat
          z_etat="$(analyser_etat_zshrc "$c_dest" "$CONFIG_DIR/$c_src")"
          _diag_warn "Config différente   : $c_dest (état : $z_etat)"
        else
          _diag_info "Config différente   : $c_dest (sauvegarde prévue avant remplacement)"
        fi
      fi
      if [[ "$c_comp" == "yazi" && -f "$c_dest" && ! -L "$c_dest" ]] && c_ligne_schema="$(detecter_cle_racine_schema_yazi "$c_dest")"; then
        _diag_warn "Clé racine \"\$schema\" détectée dans la copie installée $c_dest (ligne $c_ligne_schema) : rejetée par Yazi ; le déploiement la remplacera par la source corrigée."
      fi
    done
  fi

  # 12. Config Ghostty alternative macOS
  if declare -F warn_ghostty_macos_alt >/dev/null 2>&1; then
    warn_ghostty_macos_alt
  fi

  # 13. Espace disque, verrou actif et installations partielles
  verifier_espace_disque 500
  if declare -F verifier_verrou_lecture_seule >/dev/null 2>&1; then
    verifier_verrou_lecture_seule || true
  fi
  verifier_installations_partielles

  # 14. Bilan du diagnostic
  afficher_bilan_prerequis "$besoin_brew" "$besoin_git"
  echo ""
  if [[ "$DIAG_CRITIQUE" -gt 0 ]]; then
    log_error "Diagnostic terminé : $DIAG_CRITIQUE erreur(s) critique(s), $DIAG_AVERTISSEMENTS avertissement(s)."
    return 1
  else
    log_ok "Diagnostic terminé : aucune erreur critique ($DIAG_AVERTISSEMENTS avertissement(s))."
    return 0
  fi
}
