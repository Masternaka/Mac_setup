# ==============================================================================
# Bibliothèque : scripts/lib/sauvegarde.inc
# Objectif     : Sauvegardes vérifiées (SHA-256), manifeste versionné (v2),
#                compatibilité ascendante avec v1 (5 colonnes) et v0 (3 colonnes),
#                vérification d'intégrité, liste des sauvegardes et remplacements
#                atomiques.
# Compatibilité: macOS Bash 3.2+, set -euo pipefail.
# ==============================================================================

MANIFEST_VERSION="2"

verifier_contexte() {
  if [[ -z "${HOME:-}" || "$HOME" != /* || "$HOME" == / || ! -d "$HOME" || "$HOME" == *$'\t'* || "$HOME" == *$'\n'* ]]; then
    arreter "Variable HOME invalide ou dossier utilisateur introuvable."
  fi
  if [[ -L "$BACKUP_ROOT" ]]; then
    arreter "Dossier de sauvegarde lié refusé : $BACKUP_ROOT"
  fi
  local outil
  for outil in shasum readlink cp mkdir mv rmdir unlink dirname stat; do
    if ! command -v "$outil" >/dev/null 2>&1; then
      arreter "Commande système indispensable manquante : $outil"
    fi
  done
}

verifier_parents() {
  local dossier
  dossier="$(dirname -- "$1")"
  while [[ "$dossier" != "$HOME" && "$dossier" != / && "$dossier" != . ]]; do
    if [[ -L "$dossier" ]]; then
      arreter "Dossier parent lié refusé : $dossier"
    fi
    if [[ -e "$dossier" && ! -d "$dossier" ]]; then
      arreter "Un dossier est attendu mais un fichier existe : $dossier"
    fi
    dossier="$(dirname -- "$dossier")"
  done
}

empreinte() {
  local cible="$1"
  local resultat type
  if [[ -L "$cible" ]]; then
    type="lien"
    resultat="$(readlink -- "$cible" | shasum -a 256)" || return 1
  elif [[ -f "$cible" ]]; then
    type="fichier"
    resultat="$(shasum -a 256 < "$cible")" || return 1
  elif [[ ! -e "$cible" ]]; then
    printf 'absent\n'
    return 0
  else
    arreter "Type de fichier non pris en charge : $cible"
  fi
  printf '%s-%s\n' "$type" "${resultat%% *}"
}

permissions_fichier() {
  local cible="$1"
  if [[ -L "$cible" ]]; then
    printf 'lien\n'
  elif [[ -e "$cible" ]]; then
    stat -f '%Lp' "$cible" 2>/dev/null || printf 'inconnu\n'
  else
    printf 'absent\n'
  fi
}

copier_et_verifier() {
  local source="$1" cible="$2" attendu="$3" obtenu
  run mkdir -p "$(dirname -- "$cible")"
  run cp -pRP -- "$source" "$cible"
  if [[ "${DRY_RUN:-1}" -eq 0 ]]; then
    obtenu="$(empreinte "$cible")"
    if [[ "$obtenu" != "$attendu" ]]; then
      arreter "Copie non conforme (empreinte différente) : $cible"
    fi
  fi
}

# Préparer la copie sur le même volume puis remplacer atomiquement.
# Sur macOS, mv -h remplace le lien lui-même, même s'il pointe vers un répertoire.
remplacer() {
  local source="$1" dest="$2" avant="$3" apres="$4" actuel dossier
  verifier_parents "$dest"
  dossier="${dest}.mac-setup-$$"
  run mkdir -p "$(dirname -- "$dest")"
  run mkdir -m 700 "$dossier"
  if [[ "${DRY_RUN:-1}" -eq 0 ]] && declare -F enregistrer_temp >/dev/null 2>&1; then
    enregistrer_temp "$dossier/copie"
    enregistrer_temp "$dossier"
  fi
  copier_et_verifier "$source" "$dossier/copie" "$apres"
  actuel="$(empreinte "$dest")"
  if [[ "$actuel" != "$avant" ]]; then
    if [[ "${DRY_RUN:-1}" -eq 0 ]]; then
      unlink "$dossier/copie" 2>/dev/null || true
      rmdir "$dossier" 2>/dev/null || true
    fi
    arreter "Fichier modifié pendant l'opération : $dest"
  fi
  run mv -fh -- "$dossier/copie" "$dest"
  run rmdir -- "$dossier"
}

ajouter_ligne() {
  printf '%s\n' "$2" >> "$1"
}

# Enregistre l'état initial complet dans etat-initial.txt (métadonnées versionnées).
enregistrer_etat_initial() {
  local backup_dir="$1"
  local profil="${2:-personnalise}"
  local composants="${3:-tous}"
  local fichier="$backup_dir/etat-initial.txt"

  if [[ "${DRY_RUN:-1}" -eq 1 ]]; then
    log_info "[SIMULATION] Enregistrement de l'état initial dans $fichier"
    return 0
  fi

  local macos_ver arch
  macos_ver="$(sw_vers -productVersion 2>/dev/null || echo 'inconnu')"
  arch="$(uname -m 2>/dev/null || echo 'inconnu')"

  (
    umask 077
    {
      printf 'format_version=%s\n' "$MANIFEST_VERSION"
      printf 'date=%s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')"
      printf 'macos=%s\n' "$macos_ver"
      printf 'architecture=%s\n' "$arch"
      printf 'profil=%s\n' "$profil"
      printf 'composants=%s\n' "$composants"
      printf '\n[homebrew_formules_presentes]\n'
      if command -v brew >/dev/null 2>&1; then
        brew list --formula -1 2>/dev/null || printf '# lecture_impossible\n'
      else
        printf '# homebrew_absent\n'
      fi
      printf '\n[homebrew_casks_presents]\n'
      if command -v brew >/dev/null 2>&1; then
        brew list --cask -1 2>/dev/null || printf '# lecture_impossible\n'
      else
        printf '# homebrew_absent\n'
      fi
      printf '\n[plugins_git_initiaux]\n'
      local entree nom url type_dest branche sentinelle rdir rev
      for entree in "${GIT_REPOS_INVENTAIRE[@]}"; do
        IFS='|' read -r nom url type_dest branche sentinelle <<< "$entree"
        rdir="$(resoudre_chemin_repo "$nom" "$type_dest")"
        if [[ -d "$rdir/.git" ]]; then
          rev="$(GIT_OPTIONAL_LOCKS=0 git -C "$rdir" rev-parse HEAD 2>/dev/null || echo 'inconnu')"
          printf '%s\tpresent\t%s\n' "$nom" "$rev"
        elif [[ -d "$rdir" ]]; then
          printf '%s\tincomplet\t-\n' "$nom"
        else
          printf '%s\tabsent\t-\n' "$nom"
        fi
      done
      printf '\n[yazi_flavors_initiaux]\n'
      local fl fdir
      for fl in "${YAZI_FLAVORS_INVENTAIRE[@]}"; do
        fdir="$YAZI_FLAVORS_DIR/$fl.yazi"
        if [[ -f "$fdir/flavor.toml" ]]; then
          printf '%s\tpresent\n' "$fl"
        elif [[ -d "$fdir" ]]; then
          printf '%s\tincomplet\n' "$fl"
        else
          printf '%s\tabsent\n' "$fl"
        fi
      done
    } > "$fichier"
  )
}

# Enregistre les logiciels ajoutés par Mac_setup dans la sauvegarde courante.
enregistrer_ajouts_session() {
  local backup_dir="$1"
  local section="$2"
  local item="$3"
  if [[ "${DRY_RUN:-1}" -eq 1 || -z "$backup_dir" || ! -d "$backup_dir" ]]; then
    return 0
  fi
  (
    umask 077
    printf '%s\t%s\n' "$section" "$item" >> "$backup_dir/ajouts-session.tsv"
  )
}

# Liste les sauvegardes disponibles dans BACKUP_ROOT (lecture seule).
lister_sauvegardes() {
  if [[ ! -d "$BACKUP_ROOT" ]]; then
    log_info "Aucun dossier de sauvegarde trouvé dans $BACKUP_ROOT."
    return 0
  fi

  local count=0 candidate nom manifest format nb_lignes etat_sceau
  for candidate in "$BACKUP_ROOT"/shell-*; do
    if [[ ! -d "$candidate" || -L "$candidate" ]]; then
      continue
    fi
    nom="$(basename -- "$candidate")"
    manifest="$candidate/manifest.tsv"
    if [[ ! -f "$manifest" ]]; then
      printf '  - %-30s [INCOMPLET : manifest.tsv absent]\n' "$nom"
      count=$((count + 1))
      continue
    fi

    local entete=""
    IFS= read -r entete < "$manifest" || true
    case "$entete" in
      $'version\tetat\trelatif\tdestination\tpermissions\tavant\tdeploie') format="v2" ;;
      $'etat\trelatif\tdestination\tavant\tdeploie') format="v1" ;;
      $'etat\trelatif\tdestination') format="v0 (ancien)" ;;
      *) format="inconnu" ;;
    esac

    if [[ -f "$candidate/manifest.sha256" ]]; then
      local somme_actuelle somme_attendue
      somme_actuelle="$(empreinte "$manifest" 2>/dev/null || echo 'err')"
      somme_attendue="$(< "$candidate/manifest.sha256")"
      if [[ "$somme_actuelle" == "$somme_attendue" ]]; then
        etat_sceau="intègre"
      else
        etat_sceau="ALTÉRÉ"
      fi
    elif [[ "$format" == "v0 (ancien)" ]]; then
      etat_sceau="sans empreinte"
    else
      etat_sceau="INCOMPLET (sceau absent)"
    fi

    nb_lignes=$(($(wc -l < "$manifest" | tr -d ' ') - 1))
    if [[ "$nb_lignes" -lt 0 ]]; then nb_lignes=0; fi

    printf '  - %-30s | format: %-11s | fichiers: %2d | état: %s\n' "$nom" "$format" "$nb_lignes" "$etat_sceau"
    count=$((count + 1))
  done

  if [[ "$count" -eq 0 ]]; then
    log_info "Aucune sauvegarde shell-* trouvée dans $BACKUP_ROOT."
  else
    log_info "Total : $count sauvegarde(s) trouvée(s) dans $BACKUP_ROOT."
  fi
}
