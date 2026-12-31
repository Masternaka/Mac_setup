#!/usr/bin/env bash
# ==============================================================================
# Script      : mac-setup.sh
# Objectif    : Assistant interactif principal pour diagnostiquer, installer,
#               mettre à jour, sauvegarder et restaurer l'environnement macOS
#               Mac_setup.
#
# Cible       : macOS (Apple Silicon et Intel), compatible Bash 3.2+.
# Prérequis   : Aucun outil graphique ni dépendance supplémentaire pour le menu.
#
# Options     :
#   --dry-run        Mode simulation par défaut (aucune modification)
#   --apply          Active le mode application réelle (avec confirmation)
#   --status         Lance directement le diagnostic complet puis quitte
#   --check          Alias de --status
#   --log            Transmet l'activation du journal aux scripts en --apply
#   -h, --help       Affiche cette aide
#
# Effets sur le système :
#   Aucun en mode simulation (défaut). En mode --apply, délègue aux scripts
#   spécialisés (scripts/setup-shell.sh, scripts/update-shell.sh,
#   rollback/rollback-shell.sh) après confirmation explicite. Sur un Mac vierge,
#   le choix 15 peut lancer les installateurs Apple et Homebrew (réseau requis).
#   Ces prérequis ne sont pas supprimés par la restauration du projet.
#
# Retour arrière :
#   Accessible depuis la section SAUVEGARDES du menu ou via :
#     bash rollback/rollback-shell.sh --dry-run
#     bash rollback/rollback-shell.sh --apply
# ==============================================================================

set -euo pipefail

# --- Constantes et chemins ---
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_DIR="$PROJECT_DIR/scripts"
CONFIG_DIR="$PROJECT_DIR/config"
ROLLBACK_SCRIPT="$PROJECT_DIR/rollback/rollback-shell.sh"
SETUP_SCRIPT="$SCRIPT_DIR/setup-shell.sh"
UPDATE_SCRIPT="$SCRIPT_DIR/update-shell.sh"

OH_MY_ZSH_DIR="$HOME/.oh-my-zsh"
ZSH_CUSTOM_DIR="${ZSH_CUSTOM:-$OH_MY_ZSH_DIR/custom}"
BACKUP_ROOT="$HOME/.mac-setup-backups"
YAZI_FLAVORS_DIR="$HOME/.config/yazi/flavors"

# --- Chargement des bibliothèques (lecture seule pour l'affichage) ---
# shellcheck source=scripts/lib/commun.inc
source "$SCRIPT_DIR/lib/commun.inc"
# shellcheck source=scripts/lib/inventaire.inc
source "$SCRIPT_DIR/lib/inventaire.inc"
# shellcheck source=scripts/lib/sauvegarde.inc
source "$SCRIPT_DIR/lib/sauvegarde.inc"
# shellcheck source=scripts/lib/zsh-protection.inc
source "$SCRIPT_DIR/lib/zsh-protection.inc"
# shellcheck source=scripts/lib/diagnostic.inc
source "$SCRIPT_DIR/lib/diagnostic.inc"

# --- Modes ---
DRY_RUN=1
SEEN_DRY_RUN=0
SEEN_APPLY=0
DIRECT_STATUS=0

# --- Aide ---
usage() {
  cat <<'EOF'
Usage : bash mac-setup.sh [OPTIONS]

Assistant interactif principal de Mac_setup.
Par défaut, toutes les actions sont lancées en mode SIMULATION (--dry-run).

Options :
  --dry-run        Mode simulation par défaut (aucune modification)
  --apply          Mode application réelle (confirmations supplémentaires actives)
  --status         Exécute directement le diagnostic complet (lecture seule)
  --check          Alias de --status
  --log            Active le journal persistant pour les opérations --apply
  -h, --help       Affiche cette aide

Choix 15 : prépare les outils Apple et Homebrew sur le Mac cible.
Avec --apply, chaque installation requiert une confirmation locale.

Exemples :
  bash mac-setup.sh
  bash mac-setup.sh --status
  bash mac-setup.sh --apply
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dry-run)
        SEEN_DRY_RUN=1
        DRY_RUN=1
        ;;
      --apply)
        SEEN_APPLY=1
        DRY_RUN=0
        ;;
      --status|--check)
        DIRECT_STATUS=1
        ;;
      --log)
        ENABLE_LOG=1
        ;;
      -h|--help)
        usage
        exit "$EXIT_OK"
        ;;
      *)
        log_error "Option inconnue : $1"
        usage >&2
        exit "$EXIT_USAGE"
        ;;
    esac
    shift
  done

  if [[ "$SEEN_DRY_RUN" -eq 1 && "$SEEN_APPLY" -eq 1 ]]; then
    log_error "Les options --dry-run et --apply sont incompatibles."
    exit "$EXIT_USAGE"
  fi
}

# Construit les drapeaux communs transmis aux scripts enfants.
construire_drapeaux_mode() {
  CHILD_FLAGS=()
  if [[ "$DRY_RUN" -eq 1 ]]; then
    CHILD_FLAGS+=("--dry-run")
  else
    CHILD_FLAGS+=("--apply")
    if [[ "$ENABLE_LOG" -eq 1 ]]; then
      CHILD_FLAGS+=("--log")
    fi
  fi
}

# Confirmation supplémentaire avant une opération sensible en mode réel.
confirmer_operation_sensible() {
  local description
  if [[ "$DRY_RUN" -eq 1 ]]; then
    return 0
  fi
  echo ""
  for description in "$@"; do
    log_info "$description"
  done
  echo ""
  local rep=""
  if ! rep="$(lire_reponse '  Confirmer cette opération ? [o/N] : ')"; then
    log_warn "Fin d'entrée détectée : opération annulée."
    return 1
  fi
  if [[ "$rep" == "o" || "$rep" == "O" ]]; then
    return 0
  fi
  log_info "Opération annulée."
  return 1
}

pause_retour_menu() {
  if [[ ! -t 0 ]]; then
    return 0
  fi
  echo ""
  lire_reponse "  Appuie sur Entrée pour revenir au menu..." >/dev/null || true
}

detecter_etat_homebrew_court() {
  local chemin prefixe
  if ! chemin="$(trouver_homebrew)"; then
    printf 'Non détecté'
  elif ! prefixe="$("$chemin" --prefix 2>/dev/null)" || [[ "$prefixe" != /* ]]; then
    printf 'À vérifier (%s)' "$chemin"
  elif ! command -v brew >/dev/null 2>&1; then
    printf 'Hors PATH (%s)' "$chemin"
  else
    printf 'Installé (%s)' "$prefixe"
  fi
}

# Version épinglée de l’installateur officiel. Mettre à jour les deux valeurs ensemble.
installer_homebrew_officiel() (
  local revision="1df8e3f87f3a84ebc3ec2ebde1e17fcd44909b68"
  local attendu="1a3e980f037257256f665a6dd3a67091d6f760e62459ea73c1bbd2e454c6530b"
  local somme utilisateur
  utilisateur="$(/usr/bin/id -un)" || return 1
  [[ "$DRY_RUN" -eq 0 && -t 0 && "$EUID" -ne 0 ]] || return 1
  dossier="$(run /usr/bin/mktemp -d /private/tmp/mac-setup-brew.XXXXXXXX)" || return 1
  [[ "$dossier" == /private/tmp/mac-setup-brew.???????? && -d "$dossier" && ! -L "$dossier" ]] || return 1
  fichier="$dossier/install.sh"
  trap 'run /bin/rm -f -- "$fichier" && run /bin/rmdir "$dossier"' EXIT
  trap 'exit 1' HUP INT TERM
  run /usr/bin/curl -q --fail --silent --show-error --proto '=https' --max-time 90 \
    --output "$fichier" "https://raw.githubusercontent.com/Homebrew/install/$revision/install.sh" || return 1
  somme="$(/usr/bin/shasum -a 256 "$fichier")" || return 1
  if [[ "${somme%% *}" != "$attendu" ]]; then
    log_error "Empreinte SHA-256 inattendue. Installateur Homebrew refusé."
    return 1
  fi
  log_ok "Empreinte de l’installateur Homebrew vérifiée."
  run /usr/bin/env -i HOME="$HOME" USER="$utilisateur" SHELL=/bin/zsh \
    PATH=/usr/bin:/bin:/usr/sbin:/sbin TERM="${TERM:-dumb}" INTERACTIVE=1 /bin/bash "$fichier"
)

# Isoler les ajustements du PATH et revérifier après chaque installateur.
guider_preparation() (
  local reponse apple_lance=0 brew_lance=0
  local outil
  if [[ "$(uname -s)" != Darwin || "$EUID" -eq 0 ]]; then
    log_error "Utilise un compte utilisateur macOS normal pour préparer ce Mac."
    return 0
  fi
  while true; do
    verifier_prerequis_logiciels 1 1 plan
    if [[ "$PREREQUIS_MANQUANTS" -eq 0 ]]; then
      log_ok "Prérequis prêts. Utilise le choix 1 pour le diagnostic complet."
      return 0
    fi
    if [[ "$OUTILS_APPLE_DISPONIBLES" -eq 0 ]]; then
      if [[ "$apple_lance" -eq 0 && ( -d /Library/Developer/CommandLineTools || -d /Applications/Xcode.app ) ]]; then
        log_warn "Outils Apple déjà présents ou incomplets. Vérifie la sélection active avant de continuer."
        afficher_bilan_prerequis 1 1
        return 0
      fi
      if [[ "$DRY_RUN" -eq 1 ]]; then
        run /usr/bin/xcode-select --install
        log_info "[SIMULATION] Attendre la confirmation Apple, puis revérifier les outils et Git."
      elif [[ "$apple_lance" -eq 0 ]]; then
        confirmer_operation_sensible "Installer les Command Line Tools avec Apple" || return 0
        if ! run /usr/bin/xcode-select --install; then
          log_error "Impossible de lancer l’installation Apple. Vérifie les outils déjà présents."
          return 0
        fi
        apple_lance=1
      fi
      if [[ "$DRY_RUN" -eq 0 ]]; then
        if ! reponse="$(lire_reponse "  Termine l'installation Apple. Revérifier maintenant ? [o/N] : ")"; then
          return 0
        fi
        [[ "$reponse" == o || "$reponse" == O ]] || return 0
        continue
      fi
    elif [[ "$GIT_DISPONIBLE" -eq 0 ]]; then
      afficher_bilan_prerequis 1 1
      return 0
    fi

    if [[ "$BREW_DISPONIBLE" -eq 0 ]]; then
      if trouver_homebrew >/dev/null || [[ -e /opt/homebrew || -L /opt/homebrew ||
          -e /usr/local/Homebrew || -L /usr/local/Homebrew || -e /usr/local/bin/brew || -L /usr/local/bin/brew ]]; then
        log_warn "Installation Homebrew existante ou incomplète. Vérifie son état avant de poursuivre."
        return 0
      fi
      if [[ "$DRY_RUN" -eq 1 ]]; then
        log_info "[SIMULATION] Après validation de Git, télécharger, vérifier et lancer l’installateur officiel Homebrew."
      elif [[ "$brew_lance" -eq 0 ]]; then
        for outil in /usr/bin/mktemp /usr/bin/curl /usr/bin/shasum /usr/bin/env /usr/bin/id /bin/bash /bin/rm /bin/rmdir; do
          if [[ ! -x "$outil" ]]; then
            log_error "Commande nécessaire à la préparation introuvable : $outil"
            return 0
          fi
        done
        log_warn "Homebrew peut demander un mot de passe administrateur. La restauration du projet conserve les prérequis."
        confirmer_operation_sensible "Télécharger et installer Homebrew depuis le dépôt officiel" || return 0
        if ! installer_homebrew_officiel; then
          log_error "Installation Homebrew interrompue. Vérifie les messages précédents."
          return 0
        fi
        brew_lance=1
        continue
      else
        log_error "Homebrew reste indisponible après installation. Vérifie les instructions de l’installateur."
        return 0
      fi
    fi
    log_info "Pour préparer le Mac cible, lance bash mac-setup.sh --apply puis choisis 15."
    return 0
  done
)

afficher_entete_menu() {
  local mode_txt mode_col
  if [[ "$DRY_RUN" -eq 1 ]]; then
    mode_txt="SIMULATION"
    mode_col="$C_CYAN"
  else
    mode_txt="APPLICATION (--apply)"
    mode_col="$C_YELLOW"
  fi

  local cols
  cols="$(largeur_separateur)"

  echo ""
  if [[ "$cols" -ge 48 ]]; then
    printf '%s╔══════════════════════════════════════════════╗%s\n' "$C_BOLD" "$C_RESET"
    printf '%s║                  MAC SETUP                   ║%s\n' "$C_BOLD" "$C_RESET"
    printf '%s║          Assistant de configuration          ║%s\n' "$C_BOLD" "$C_RESET"
    printf '%s╚══════════════════════════════════════════════╝%s\n' "$C_BOLD" "$C_RESET"
  else
    printf '%s=== MAC SETUP — Assistant ===%s\n' "$C_BOLD" "$C_RESET"
  fi

  echo ""
  printf '  %sInformations système%s\n' "$C_BOLD" "$C_RESET"
  printf '  macOS        : %s\n' "$(detecter_macos)"
  printf '  Architecture : %s\n' "$(detecter_architecture)"
  printf '  Shell        : %s\n' "${SHELL:-inconnu}"
  printf '  Homebrew     : %s\n' "$(detecter_etat_homebrew_court)"
  printf '  Mode         : %s%s%s\n' "$mode_col" "$mode_txt" "$C_RESET"
  echo ""
  printf '  %s── DIAGNOSTIC ──────────────────────────────%s\n' "$C_DIM" "$C_RESET"
  echo ""
  printf '   1. Analyser mon Mac\n'
  printf '   2. Vérifier les conflits\n'
  echo ""
  printf '  %s── INSTALLATION ─────────────────────────────%s\n' "$C_DIM" "$C_RESET"
  echo ""
  printf '   3. Configurer le terminal (profil Terminal)\n'
  printf '   4. Installer les outils de développement (profil Dev)\n'
  printf '   5. Installer les applications (IA / Apps)\n'
  printf '   6. Installation personnalisée (choix des profils)\n'
  printf '   7. Installation complète (profil Complet)\n'
  echo ""
  printf '  %s── MAINTENANCE ──────────────────────────────%s\n' "$C_DIM" "$C_RESET"
  echo ""
  printf '   8. Vérifier les mises à jour\n'
  printf '   9. Mettre à jour les composants\n'
  printf "  10. Vérifier l'intégrité des sauvegardes\n"
  echo ""
  printf '  %s── SAUVEGARDES ──────────────────────────────%s\n' "$C_DIM" "$C_RESET"
  echo ""
  printf '  11. Créer une sauvegarde\n'
  printf '  12. Consulter les sauvegardes\n'
  printf '  13. Vérifier une sauvegarde\n'
  printf '  14. Restaurer une sauvegarde\n'
  echo ""
  printf '  %s── PRÉPARATION ──────────────────────────────%s\n' "$C_DIM" "$C_RESET"
  echo ""
  printf '  15. Préparer un Mac vierge (outils Apple et Homebrew)\n'
  echo ""
  printf '  %s─────────────────────────────────────────────%s\n' "$C_DIM" "$C_RESET"
  echo ""
  printf '   0. Quitter\n'
  echo ""
}

# --- Actions du menu ---
action_verifier_conflits() {
  echo ""
  log_info "=== Vérification des conflits de configuration (lecture seule) ==="
  local entree src rel dest etat
  for entree in "${CONFIG_FILES_INVENTAIRE[@]}"; do
    IFS='|' read -r src rel _ <<< "$entree"
    dest="$HOME/$rel"
    if [[ "$rel" == ".zshrc" ]]; then
      etat="$(analyser_etat_zshrc "$dest" "$CONFIG_DIR/$src")"
      case "$etat" in
        absent) log_info "Le fichier ~/.zshrc est absent (aucun conflit)" ;;
        identique) log_ok "Le fichier ~/.zshrc est identique au projet" ;;
        *)
          log_warn "Le fichier ~/.zshrc est en conflit potentiel (état : $etat)"
          if [[ -f "$dest" ]]; then
            detecter_outils_zshrc "$dest"
            local nb="${#ZSHRC_OUTILS_DETECTES[@]}"
            if [[ "$nb" -gt 0 ]]; then
              log_info "  Outils détectés dans ~/.zshrc :"
              local i
              for ((i = 0; i < nb; i++)); do
                printf '    - %s\n' "${ZSHRC_OUTILS_DETECTES[i]}"
              done
            fi
          fi
          ;;
      esac
    else
      if [[ -L "$dest" ]]; then
        log_warn "Lien symbolique : $dest -> $(readlink -- "$dest" 2>/dev/null || echo '?')"
      elif [[ ! -e "$dest" ]]; then
        log_info "Absent : $dest"
      elif [[ -d "$dest" ]]; then
        log_error "Dossier inattendu : $dest"
      elif cmp -s "$CONFIG_DIR/$src" "$dest"; then
        log_ok "Identique : $dest"
      else
        log_warn "Fichier différent (sera sauvegardé) : $dest"
      fi
    fi
  done
}

choisir_mode_homebrew() {
  SELECTED_BREW_MODE="manquants"
  echo ""
  printf '  Stratégie Homebrew :\n'
  printf '    1. Installer uniquement les logiciels manquants (défaut)\n'
  printf '    2. Mettre à jour les outils sélectionnés du projet\n'
  printf '    3. Sélectionner individuellement les logiciels\n'
  printf '    4. Ignorer Homebrew\n'
  printf '    0. Retour au menu principal\n'
  echo ""
  local rep=""
  if ! rep="$(lire_reponse '  Ton choix [1] : ')"; then
    return 1
  fi
  case "${rep:-1}" in
    1) SELECTED_BREW_MODE="manquants" ;;
    2) SELECTED_BREW_MODE="maj" ;;
    3) SELECTED_BREW_MODE="selection" ;;
    4) SELECTED_BREW_MODE="ignorer" ;;
    0) return 1 ;;
    *)
      log_warn "Choix invalide : $rep"
      return 1
      ;;
  esac
  return 0
}

lancer_setup_profil() {
  local profil="$1"
  local brew_mode="${2:-manquants}"
  construire_drapeaux_mode
  local titre="Installation du profil « $profil »"
  if [[ "$profil" == "complet" ]]; then
    titre="Installation complète"
  fi
  local messages=("$titre")
  if [[ "$profil" == "complet" ]]; then
    local fichier
    for fichier in Brewfile Brewfile.ia Brewfile.apps; do
      lire_brewfile "$CONFIG_DIR/$fichier" || return 1
      messages+=("$fichier — casks proposés : ${BREW_CASKS[*]}")
    done
  fi
  if [[ "$profil" == "minimal" ]]; then
    messages+=("Configurations uniquement, sans installation Homebrew.")
  else
    messages+=("Homebrew : $(description_mode_homebrew "$brew_mode")")
    if [[ "$brew_mode" == "manquants" ]]; then
      messages+=("Les logiciels déjà installés seront conservés.")
    fi
  fi
  if confirmer_operation_sensible "${messages[@]}"; then
    bash "$SETUP_SCRIPT" "${CHILD_FLAGS[@]}" --profile "$profil" --brew-mode "$brew_mode" || true
  fi
}

sous_menu_applications() {
  echo ""
  printf '  Groupes facultatifs :\n'
  printf '    1. Outils IA (config/Brewfile.ia)\n'
  printf '    2. Applications personnelles (config/Brewfile.apps)\n'
  printf '    0. Retour au menu principal\n'
  echo ""
  local rep=""
  if ! rep="$(lire_reponse '  Ton choix [0] : ')"; then
    return 0
  fi
  case "${rep:-0}" in
    1)
      choisir_mode_homebrew && lancer_setup_profil "ia" "$SELECTED_BREW_MODE"
      ;;
    2)
      choisir_mode_homebrew && lancer_setup_profil "apps" "$SELECTED_BREW_MODE"
      ;;
    0) return 0 ;;
    *) log_warn "Choix invalide : $rep" ;;
  esac
}

sous_menu_personnalise() {
  echo ""
  printf '  Choisir un profil :\n'
  printf '    1. Minimal (configurations uniquement)\n'
  printf '    2. Terminal (CLI + Oh My Zsh + plugins + Yazi + configs)\n'
  printf '    3. Développement (Terminal + Ghostty + police)\n'
  printf '    4. Intelligence artificielle (Brewfile.ia)\n'
  printf '    5. Applications personnelles (Brewfile.apps)\n'
  printf '    6. Complet (tous les composants)\n'
  printf '    7. Personnalisé (choisir chaque composant)\n'
  printf '    0. Retour au menu principal\n'
  echo ""
  local rep="" profil=""
  if ! rep="$(lire_reponse '  Ton choix [0] : ')"; then
    return 0
  fi
  case "${rep:-0}" in
    1) profil="minimal" ;;
    2) profil="terminal" ;;
    3) profil="dev" ;;
    4) profil="ia" ;;
    5) profil="apps" ;;
    6) profil="complet" ;;
    7) profil="personnalise" ;;
    0) return 0 ;;
    *)
      log_warn "Choix invalide : $rep"
      return 0
      ;;
  esac
  if choisir_mode_homebrew; then
    lancer_setup_profil "$profil" "$SELECTED_BREW_MODE"
  fi
}

sous_menu_restaurer() {
  echo ""
  bash "$ROLLBACK_SCRIPT" --list || true
  echo ""
  printf '  Options de restauration :\n'
  printf '    1. Restaurer la dernière sauvegarde (complète)\n'
  printf '    2. Restaurer uniquement ~/.zshrc depuis la dernière sauvegarde\n'
  printf '    3. Restaurer une sauvegarde précise (chemin complet)\n'
  printf '    0. Retour au menu principal\n'
  echo ""
  local rep="" chemin=""
  if ! rep="$(lire_reponse '  Ton choix [0] : ')"; then
    return 0
  fi
  construire_drapeaux_mode
  case "${rep:-0}" in
    1)
      if confirmer_operation_sensible "Restauration complète depuis la dernière sauvegarde"; then
        bash "$ROLLBACK_SCRIPT" "${CHILD_FLAGS[@]}" || true
      fi
      ;;
    2)
      if confirmer_operation_sensible "Restauration sélective de ~/.zshrc"; then
        bash "$ROLLBACK_SCRIPT" "${CHILD_FLAGS[@]}" --only ".zshrc" || true
      fi
      ;;
    3)
      if ! chemin="$(lire_reponse '  Chemin du dossier de sauvegarde : ')" || [[ -z "$chemin" ]]; then
        log_info "Restauration annulée."
        return 0
      fi
      if confirmer_operation_sensible "Restauration depuis $chemin"; then
        bash "$ROLLBACK_SCRIPT" "${CHILD_FLAGS[@]}" --backup "$chemin" || true
      fi
      ;;
    0) return 0 ;;
    *) log_warn "Choix invalide : $rep" ;;
  esac
}

# --- Boucle principale ---
boucle_menu() {
  if [[ ! -t 0 ]]; then
    log_error "Le menu interactif requiert un terminal interactif."
    log_info "Utilise --status pour un diagnostic non interactif, ou appelle directement scripts/setup-shell.sh."
    exit "$EXIT_USAGE"
  fi

  local choix=""
  while true; do
    afficher_entete_menu
    if ! choix="$(lire_reponse '  Ton choix : ')"; then
      echo ""
      log_info "Fin d'entrée détectée. Fermeture de Mac_setup."
      exit "$EXIT_OK"
    fi

    case "$choix" in
      1)
        bash "$SETUP_SCRIPT" --status || true
        pause_retour_menu
        ;;
      2)
        action_verifier_conflits
        pause_retour_menu
        ;;
      3)
        lancer_setup_profil "terminal" "manquants"
        pause_retour_menu
        ;;
      4)
        lancer_setup_profil "dev" "manquants"
        pause_retour_menu
        ;;
      5)
        sous_menu_applications
        pause_retour_menu
        ;;
      6)
        sous_menu_personnalise
        pause_retour_menu
        ;;
      7)
        lancer_setup_profil "complet" "manquants"
        pause_retour_menu
        ;;
      8)
        bash "$UPDATE_SCRIPT" --check || true
        pause_retour_menu
        ;;
      9)
        construire_drapeaux_mode
        local choix_casks description_maj="Mise à jour des outils CLI, Oh My Zsh, plugins et Yazi"
        if ! choix_casks="$(lire_reponse '  Inclure Ghostty et JetBrains Mono Nerd Font déjà installés par Homebrew ? [o/N] : ')"; then
          log_info "Mise à jour annulée."
          continue
        fi
        if [[ "$choix_casks" == [oO] ]]; then
          CHILD_FLAGS+=("--include-core-casks")
          description_maj+=", Ghostty et JetBrains Mono Nerd Font"
        fi
        if confirmer_operation_sensible "$description_maj"; then
          bash "$UPDATE_SCRIPT" "${CHILD_FLAGS[@]}" || true
        fi
        pause_retour_menu
        ;;
      10)
        bash "$ROLLBACK_SCRIPT" --verify || true
        pause_retour_menu
        ;;
      11)
        construire_drapeaux_mode
        if confirmer_operation_sensible "Création d'une sauvegarde horodatée de l'état actuel"; then
          bash "$SETUP_SCRIPT" "${CHILD_FLAGS[@]}" --backup-only || true
        fi
        pause_retour_menu
        ;;
      12)
        bash "$ROLLBACK_SCRIPT" --list || true
        pause_retour_menu
        ;;
      13)
        local chemin_verif=""
        bash "$ROLLBACK_SCRIPT" --list || true
        echo ""
        if chemin_verif="$(lire_reponse '  Chemin de la sauvegarde (Entrée = dernière) : ')"; then
          if [[ -n "$chemin_verif" ]]; then
            bash "$ROLLBACK_SCRIPT" --verify --backup "$chemin_verif" || true
          else
            bash "$ROLLBACK_SCRIPT" --verify || true
          fi
        fi
        pause_retour_menu
        ;;
      14)
        sous_menu_restaurer
        pause_retour_menu
        ;;
      15)
        guider_preparation
        pause_retour_menu
        ;;
      0)
        log_info "À bientôt !"
        exit "$EXIT_OK"
        ;;
      *)
        log_warn "Choix invalide : '$choix'. Choisis un nombre entre 0 et 15."
        ;;
    esac
  done
}

main() {
  parse_args "$@"

  if [[ "$DIRECT_STATUS" -eq 1 ]]; then
    exec bash "$SETUP_SCRIPT" --status
  fi

  boucle_menu
}

main "$@"
