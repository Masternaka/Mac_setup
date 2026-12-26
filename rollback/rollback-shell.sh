#!/usr/bin/env bash
# ==============================================================================
# Script      : rollback-shell.sh
# Objectif    : Vérifier, lister et restaurer les fichiers de configuration à
#               partir d'une sauvegarde créée par scripts/setup-shell.sh.
#
# Cible       : macOS (Apple Silicon et Intel), compatible Bash 3.2+.
# Prérequis   : Un dossier de sauvegarde horodaté dans ~/.mac-setup-backups/
#               contenant un fichier manifest.tsv (v2, v1 ou v0 compatible).
#
# Options     :
#   --dry-run            Mode simulation par défaut (aucune modification)
#   --apply              Applique réellement la restauration
#   --backup <chemin>    Spécifie un dossier de sauvegarde précis (défaut : dernier)
#   --list               Liste les sauvegardes disponibles (lecture seule)
#   --verify             Vérifie l'intégrité d'une sauvegarde sans restaurer
#   --only <relatif>     Restauration sélective d'un fichier géré (répétable)
#   --log                Active un journal persistant (uniquement avec --apply)
#   -h, --help           Affiche cette aide
#
# Effets sur le système (uniquement avec --apply) :
#   - Verrouille l'opération contre les exécutions simultanées
#   - Crée une copie de secours horodatée des fichiers présents avant modification
#   - Restaure chaque fichier marqué "existant" depuis la sauvegarde vérifiée
#   - Retire chaque fichier marqué "nouveau" uniquement s'il n'a pas été modifié
#     (ou après confirmation explicite RESTAURER)
#   - Ne supprime jamais les anciennes sauvegardes
#   - Ne désinstalle jamais automatiquement les formules Homebrew ni ~/.oh-my-zsh
# ==============================================================================

set -euo pipefail

# --- Constantes et chemins ---
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CONFIG_DIR="$PROJECT_DIR/config"

BACKUP_ROOT="$HOME/.mac-setup-backups"
OH_MY_ZSH_DIR="$HOME/.oh-my-zsh"
ZSH_CUSTOM_DIR="${ZSH_CUSTOM:-$OH_MY_ZSH_DIR/custom}"
YAZI_FLAVORS_DIR="$HOME/.config/yazi/flavors"

# --- Chargement des bibliothèques ---
source "$PROJECT_DIR/scripts/lib/commun.inc"
source "$PROJECT_DIR/scripts/lib/verrou.inc"
source "$PROJECT_DIR/scripts/lib/inventaire.inc"
source "$PROJECT_DIR/scripts/lib/sauvegarde.inc"

# --- Modes et options ---
DRY_RUN=1
SEEN_DRY_RUN=0
SEEN_APPLY=0
MODE_LIST=0
MODE_VERIFY=0
TARGET_BACKUP=""
ONLY_FILES=()

# --- Plan de restauration ---
N=0
IGNORES=0
CONFLITS=0
RESTAURES=0
RETIRES=0
CHEMINS=()
ACTUELS=()
ORIGINAUX=()
PERMISSIONS_ORIG=()

# --- Aide ---
usage() {
  cat <<'EOF'
Usage : bash rollback/rollback-shell.sh [OPTIONS]

Vérifie, liste ou restaure les fichiers de configuration sauvegardés par
scripts/setup-shell.sh. Par défaut, s'exécute en mode simulation (--dry-run).

Les conflits (fichiers modifiés après déploiement ou format sans empreinte)
exigent une confirmation interactive (saisie de RESTAURER) avec --apply.
Une copie de secours est toujours créée avant toute modification.

Options :
  --dry-run            Affiche les actions prévues sans rien modifier (défaut)
  --apply              Applique réellement la restauration
  --backup <chemin>    Dossier de sauvegarde ciblé (défaut : le plus récent)
  --list               Liste les sauvegardes disponibles (lecture seule)
  --verify             Vérifie l'intégrité d'une sauvegarde sans restaurer
  --only <relatif>     Restaure uniquement le chemin relatif indiqué (ex: .zshrc)
                       Peut être répété plusieurs fois
  --log                Active un journal persistant (uniquement avec --apply)
  -h, --help           Affiche cette aide

Exemples :
  bash rollback/rollback-shell.sh --list
  bash rollback/rollback-shell.sh --verify
  bash rollback/rollback-shell.sh
  bash rollback/rollback-shell.sh --only .zshrc --apply
  bash rollback/rollback-shell.sh --backup "$HOME/.mac-setup-backups/shell-20261211_154500" --apply
EOF
}

# --- Analyse des arguments ---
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
      --list)
        MODE_LIST=1
        ;;
      --verify)
        MODE_VERIFY=1
        ;;
      --log)
        ENABLE_LOG=1
        ;;
      --backup)
        if [[ $# -lt 2 || -z "${2:-}" ]]; then
          log_error "L'option --backup attend un chemin de dossier."
          exit "$EXIT_USAGE"
        fi
        TARGET_BACKUP="$2"
        shift
        ;;
      --only)
        if [[ $# -lt 2 || -z "${2:-}" ]]; then
          log_error "L'option --only attend un chemin relatif (ex: .zshrc)."
          exit "$EXIT_USAGE"
        fi
        if ! est_config_geree "$2"; then
          log_error "Chemin non géré pour --only : $2"
          exit "$EXIT_USAGE"
        fi
        ONLY_FILES+=("$2")
        shift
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

  if [[ ( "$MODE_LIST" -eq 1 || "$MODE_VERIFY" -eq 1 ) && "$SEEN_APPLY" -eq 1 ]]; then
    log_error "Les options --list et --verify sont incompatibles avec --apply."
    exit "$EXIT_USAGE"
  fi
}

est_selectionne_only() {
  local rel="$1"
  local count="${#ONLY_FILES[@]}"
  if [[ "$count" -eq 0 ]]; then
    return 0
  fi
  local i
  for ((i = 0; i < count; i++)); do
    if [[ "${ONLY_FILES[i]}" == "$rel" ]]; then
      return 0
    fi
  done
  return 1
}

# --- Sélection de la sauvegarde ---
resolve_backup_dir() {
  if [[ -z "$TARGET_BACKUP" ]]; then
    if [[ ! -d "$BACKUP_ROOT" ]]; then
      log_error "Aucun dossier de sauvegarde trouvé dans $BACKUP_ROOT."
      exit "$EXIT_ERR"
    fi

    local latest="" candidate
    for candidate in "$BACKUP_ROOT"/shell-*; do
      if [[ -d "$candidate" && ! -L "$candidate" ]]; then
        latest="$candidate"
      fi
    done

    if [[ -z "$latest" ]]; then
      log_error "Aucune sauvegarde shell-* trouvée dans $BACKUP_ROOT."
      exit "$EXIT_ERR"
    fi
    TARGET_BACKUP="$latest"
  fi

  if [[ -L "$TARGET_BACKUP" ]]; then
    arreter "Dossier de sauvegarde lié refusé : $TARGET_BACKUP"
  fi

  if [[ ! -d "$TARGET_BACKUP" ]]; then
    log_error "Dossier de sauvegarde introuvable : $TARGET_BACKUP"
    exit "$EXIT_ERR"
  fi

  if [[ ! -f "$TARGET_BACKUP/manifest.tsv" || -L "$TARGET_BACKUP/manifest.tsv" ]]; then
    log_error "Fichier manifest.tsv introuvable ou invalide dans : $TARGET_BACKUP"
    exit "$EXIT_ERR"
  fi

  log_info "Sauvegarde sélectionnée : $TARGET_BACKUP"
}

# Validation complète avant la moindre écriture (supporte v2, v1 et v0).
preparer_plan() {
  local manifest="$TARGET_BACKUP/manifest.tsv"
  local sceau="$TARGET_BACKUP/manifest.sha256"
  local entete ligne version etat rel dest perms avant apres original actuel attendu somme
  local format_ver=0 vus="|" format_hash='^(fichier|lien)-[0-9a-f]{64}$'

  [[ -r "$manifest" ]] || arreter "Manifeste illisible : $manifest"

  {
    IFS= read -r entete || arreter "Manifeste vide."
    case "$entete" in
      $'version\tetat\trelatif\tdestination\tpermissions\tavant\tdeploie')
        format_ver=2
        [[ -f "$sceau" && ! -L "$sceau" ]] || arreter "Sauvegarde incomplète : empreinte du manifeste absente (manifest.sha256)."
        somme="$(empreinte "$manifest")"
        [[ "$somme" == "$(< "$sceau")" ]] || arreter "Manifeste altéré ou corrompu (empreinte SHA-256 non conforme)."
        log_ok "Manifeste v2 vérifié (empreinte SHA-256 valide)."
        ;;
      $'etat\trelatif\tdestination\tavant\tdeploie')
        format_ver=1
        [[ -f "$sceau" && ! -L "$sceau" ]] || arreter "Sauvegarde incomplète : empreinte du manifeste absente (manifest.sha256)."
        somme="$(empreinte "$manifest")"
        [[ "$somme" == "$(< "$sceau")" ]] || arreter "Manifeste altéré ou corrompu (empreinte SHA-256 non conforme)."
        log_ok "Manifeste v1 vérifié (empreinte SHA-256 valide)."
        ;;
      $'etat\trelatif\tdestination')
        format_ver=0
        [[ ! -e "$sceau" ]] || arreter "Format de sauvegarde incohérent (manifeste v0 avec sceau présent)."
        log_warn "Ancien manifeste v0 sans empreintes : vérification du contenu limitée."
        ;;
      *)
        arreter "Format de manifeste inconnu ou corrompu."
        ;;
    esac

    while IFS= read -r ligne || [[ -n "$ligne" ]]; do
      [[ -z "$ligne" ]] && continue
      version="" etat="" rel="" dest="" perms="" avant="" apres=""
      if [[ "$format_ver" -eq 2 ]]; then
        IFS=$'\t' read -r version etat rel dest perms avant apres <<< "$ligne"
        [[ "$version" == "2" ]] || arreter "Version de ligne invalide dans le manifeste : $version"
      elif [[ "$format_ver" -eq 1 ]]; then
        IFS=$'\t' read -r etat rel dest avant apres <<< "$ligne"
      else
        IFS=$'\t' read -r etat rel dest <<< "$ligne"
      fi

      if ! est_config_geree "$rel"; then
        arreter "Chemin non géré dans le manifeste : $rel"
      fi
      [[ "$dest" == "$HOME/$rel" && "$vus" != *"|$rel|"* ]] || arreter "Destination incorrecte ou répétée : $dest"
      vus="${vus}${rel}|"

      if [[ "$format_ver" -eq 2 ]]; then
        attendu="$version"$'\t'"$etat"$'\t'"$rel"$'\t'"$dest"$'\t'"$perms"$'\t'"$avant"$'\t'"$apres"
        [[ "$apres" == "absent" || "$apres" =~ $format_hash ]] || arreter "Empreinte de déploiement invalide : $rel"
      elif [[ "$format_ver" -eq 1 ]]; then
        attendu="$etat"$'\t'"$rel"$'\t'"$dest"$'\t'"$avant"$'\t'"$apres"
        [[ "$apres" =~ ^fichier-[0-9a-f]{64}$ ]] || arreter "Empreinte de déploiement invalide : $rel"
      else
        attendu="$etat"$'\t'"$rel"$'\t'"$dest"
      fi
      [[ "$ligne" == "$attendu" ]] || arreter "Ligne de manifeste mal formée : $rel"

      verifier_parents "$dest"

      case "$etat" in
        existant)
          original="$TARGET_BACKUP/fichiers/$rel"
          verifier_parents "$original"
          somme="$(empreinte "$original")"
          [[ "$somme" =~ $format_hash ]] || arreter "Fichier original manquant dans la sauvegarde : $rel"
          ;;
        nouveau)
          somme="absent"
          ;;
        *)
          arreter "État inconnu dans le manifeste : $etat"
          ;;
      esac

      if [[ "$format_ver" -ge 1 && "$somme" != "$avant" ]]; then
        arreter "Original corrompu dans la sauvegarde (empreinte non conforme) : $rel"
      fi

      # Filtrage sélectif (--only) après validation intégrale de la sauvegarde
      if ! est_selectionne_only "$rel"; then
        RPT_IGNORED=$((RPT_IGNORED + 1))
        continue
      fi

      actuel="$(empreinte "$dest")"
      if [[ "$actuel" == "$somme" ]]; then
        log_ok "Déjà conforme à la sauvegarde : $dest"
        IGNORES=$((IGNORES + 1))
        RPT_CONFIGS_OK=$((RPT_CONFIGS_OK + 1))
        continue
      fi

      if [[ "$format_ver" -eq 0 || "$actuel" != "$apres" ]]; then
        log_warn "Conflit détecté (modifié depuis le déploiement ou non vérifiable) : $dest"
        CONFLITS=$((CONFLITS + 1))
      fi

      CHEMINS[N]="$rel"
      ACTUELS[N]="$actuel"
      ORIGINAUX[N]="$somme"
      PERMISSIONS_ORIG[N]="$perms"
      N=$((N + 1))
    done
  } < "$manifest"

  if [[ $((N + IGNORES + RPT_IGNORED)) -eq 0 ]]; then
    arreter "Manifeste sans aucun fichier."
  fi
}

restaurer() {
  local i rel dest actuel reponse secours
  if [[ "$N" -eq 0 ]]; then
    log_ok "Aucun fichier à modifier."
    return 0
  fi

  if [[ "$CONFLITS" -gt 0 && "$DRY_RUN" -eq 0 ]]; then
    log_warn "$CONFLITS conflit(s) détecté(s). Les fichiers modifiés manuellement ne sont jamais supprimés sans ton accord."
    log_warn "Saisis exactement RESTAURER pour confirmer, ou autre chose pour annuler :"
    if ! reponse="$(lire_reponse '  Confirmation : ')" || [[ "$reponse" != "RESTAURER" ]]; then
      log_warn "Restauration annulée par l'utilisateur."
      afficher_rapport_final "Restauration annulée"
      exit "$EXIT_CANCEL"
    fi
  fi

  secours="$BACKUP_ROOT/avant-retour-$(date +%Y%m%d_%H%M%S)-$$"
  run mkdir -p -m 700 "$BACKUP_ROOT"
  run mkdir -m 700 "$secours"
  log_info "Copie de secours des fichiers actuels : $secours"

  for ((i = 0; i < N; i++)); do
    rel="${CHEMINS[i]}"
    if [[ "${ACTUELS[i]}" != "absent" ]]; then
      copier_et_verifier "$HOME/$rel" "$secours/$rel" "${ACTUELS[i]}"
      if [[ "$DRY_RUN" -eq 1 ]]; then
        RPT_BACKUPS_PLANNED=$((RPT_BACKUPS_PLANNED + 1))
      else
        RPT_BACKUPS_DONE=$((RPT_BACKUPS_DONE + 1))
      fi
    fi
  done

  for ((i = 0; i < N; i++)); do
    rel="${CHEMINS[i]}"
    dest="$HOME/$rel"
    verifier_parents "$dest"
    actuel="$(empreinte "$dest")"
    [[ "$actuel" == "${ACTUELS[i]}" ]] || arreter "Modification concurrente détectée sur : $dest"
    if [[ "${ORIGINAUX[i]}" == "absent" ]]; then
      run unlink -- "$dest"
      RETIRES=$((RETIRES + 1))
    else
      remplacer "$TARGET_BACKUP/fichiers/$rel" "$dest" "$actuel" "${ORIGINAUX[i]}"
      if [[ "$DRY_RUN" -eq 0 && -n "${PERMISSIONS_ORIG[i]}" && "${PERMISSIONS_ORIG[i]}" =~ ^[0-7]{3,4}$ && ! -L "$dest" ]]; then
        chmod "${PERMISSIONS_ORIG[i]}" "$dest" 2>/dev/null || true
      fi
      RESTAURES=$((RESTAURES + 1))
    fi
    if [[ "$DRY_RUN" -eq 1 ]]; then
      RPT_CONFIGS_TO_DEPLOY=$((RPT_CONFIGS_TO_DEPLOY + 1))
    else
      RPT_CONFIGS_DEPLOYED=$((RPT_CONFIGS_DEPLOYED + 1))
    fi
  done
}

main() {
  parse_args "$@"
  verifier_contexte

  if [[ "$MODE_LIST" -eq 1 ]]; then
    log_info "=== Sauvegardes disponibles ==="
    lister_sauvegardes
    exit "$EXIT_OK"
  fi

  resolve_backup_dir

  if [[ "$MODE_VERIFY" -eq 1 ]]; then
    log_info "=== Vérification d'intégrité (lecture seule) ==="
    preparer_plan
    log_ok "Sauvegarde intègre : $TARGET_BACKUP"
    log_info "Fichiers à restaurer/retirer : $N | Déjà conformes : $IGNORES | Conflits actuels : $CONFLITS"
    exit "$EXIT_OK"
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_info "Mode SIMULATION actif (--dry-run par défaut). Aucune modification ne sera effectuée."
  else
    log_info "Mode APPLICATION actif (--apply)."
    acquerir_verrou "rollback-shell"
    init_log_file "rollback-shell"
  fi

  preparer_plan
  restaurer

  log_info "Restaurations : $RESTAURES | Retraits : $RETIRES | Déjà conformes : $IGNORES | Conflits : $CONFLITS"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    afficher_rapport_final "Simulation de restauration réussie"
    log_info "Pour appliquer réellement : bash rollback/rollback-shell.sh --backup \"$TARGET_BACKUP\" --apply"
  else
    afficher_rapport_final "Restauration terminée avec succès"
  fi
  exit "$EXIT_OK"
}

main "$@"
