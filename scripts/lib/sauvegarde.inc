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
  for outil in shasum readlink cp mkdir mv rmdir unlink dirname stat chmod; do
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
# Un 5e argument optionnel (mode octal, ex: 600) applique et vérifie les
# permissions sur la copie temporaire avant le remplacement atomique.
remplacer() {
  local source="$1" dest="$2" avant="$3" apres="$4" mode_cible="${5:-}"
  local actuel dossier
  verifier_parents "$dest"
  if [[ -n "$mode_cible" && ! "$mode_cible" =~ ^[0-7]{3,4}$ ]]; then
    arreter "Mode de permissions invalide pour $dest : $mode_cible"
  fi
  dossier="${dest}.mac-setup-$$"
  run mkdir -p "$(dirname -- "$dest")"
  run mkdir -m 700 "$dossier"
  if [[ "${DRY_RUN:-1}" -eq 0 ]] && declare -F enregistrer_temp >/dev/null 2>&1; then
    enregistrer_temp "$dossier/copie"
    enregistrer_temp "$dossier"
  fi
  copier_et_verifier "$source" "$dossier/copie" "$apres"
  if [[ -n "$mode_cible" ]]; then
    if [[ "$DRY_RUN" -eq 0 && ( -L "$dossier/copie" || ! -f "$dossier/copie" ) ]]; then
      arreter "Copie temporaire non ordinaire : $dest"
    fi
    run chmod "$mode_cible" "$dossier/copie" || arreter "Échec du changement de permissions : $dest"
    if [[ "$DRY_RUN" -eq 0 && "$(permissions_fichier "$dossier/copie")" != "${mode_cible#0}" ]]; then
      arreter "Permissions de la copie temporaire non conformes : $dest"
    fi
  fi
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
      local entree nom type_dest rdir rev
      for entree in "${GIT_REPOS_INVENTAIRE[@]}"; do
        IFS='|' read -r nom _ type_dest _ _ <<< "$entree"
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

# Marque explicitement une session terminée proprement sans aucun changement
# de fichier de configuration (historique conservé, non restaurable par défaut).
enregistrer_marqueur_session_sans_config() {
  local backup_dir="$1"
  local profil="${2:-inconnu}"
  if [[ "${DRY_RUN:-1}" -eq 1 || -z "$backup_dir" || ! -d "$backup_dir" ]]; then
    return 0
  fi
  (
    umask 077
    {
      printf 'statut=session_sans_changement_config\n'
      printf 'profil=%s\n' "$profil"
      printf 'date=%s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')"
    } > "$backup_dir/session-sans-config"
  )
}

# Lit le profil enregistré dans le marqueur session-sans-config (ou etat-initial.txt).
_lire_profil_session() {
  local dir="$1"
  local fichier ligne
  for fichier in "$dir/session-sans-config" "$dir/etat-initial.txt"; do
    if [[ -f "$fichier" && ! -L "$fichier" ]]; then
      while IFS= read -r ligne || [[ -n "$ligne" ]]; do
        case "$ligne" in
          profil=*)
            printf '%s' "${ligne#profil=}"
            return 0
            ;;
        esac
      done < "$fichier"
    fi
  done
  printf '%s' "inconnu"
}

# Retourne 0 uniquement si le dossier est une session explicitement terminée
# sans changement de configuration : marqueur valide, manifeste v2 vide (en-tête
# seul) et sceau SHA-256 intact. Une sauvegarde incomplète ou corrompue retourne 1.
est_session_sans_config() {
  local dir="$1"
  local manifest="$dir/manifest.tsv"
  local sceau="$dir/manifest.sha256"
  local marqueur="$dir/session-sans-config"

  [[ -d "$dir" && ! -L "$dir" ]] || return 1
  [[ -f "$marqueur" && ! -L "$marqueur" ]] || return 1
  [[ -f "$manifest" && ! -L "$manifest" ]] || return 1
  [[ -f "$sceau" && ! -L "$sceau" ]] || return 1

  local marqueur_ok=0 ligne
  while IFS= read -r ligne || [[ -n "$ligne" ]]; do
    if [[ "$ligne" == "statut=session_sans_changement_config" ]]; then
      marqueur_ok=1
      break
    fi
  done < "$marqueur"
  [[ "$marqueur_ok" -eq 1 ]] || return 1

  local entete="" nb_entrees=0
  {
    IFS= read -r entete || return 1
    while IFS= read -r ligne || [[ -n "$ligne" ]]; do
      [[ -z "$ligne" ]] && continue
      nb_entrees=$((nb_entrees + 1))
    done
  } < "$manifest"

  [[ "$entete" == $'version\tetat\trelatif\tdestination\tpermissions\tavant\tdeploie' ]] || return 1
  [[ "$nb_entrees" -eq 0 ]] || return 1

  local somme_actuelle somme_attendue
  somme_actuelle="$(empreinte "$manifest" 2>/dev/null || echo '')"
  somme_attendue="$(< "$sceau")"
  [[ -n "$somme_actuelle" && "$somme_actuelle" == "$somme_attendue" ]]
}

# Retourne 0 si le dossier suit la convention de session isolée (session-*),
# hors glob shell-* et sans manifeste de sauvegarde.
est_session_isolee() {
  local dir="$1"
  local nom
  [[ -d "$dir" && ! -L "$dir" ]] || return 1
  nom="$(basename -- "$dir")"
  [[ "$nom" == session-* ]] || return 1
  [[ ! -e "$dir/manifest.tsv" && ! -L "$dir/manifest.tsv" ]]
}

# Retourne 0 si une session isolée (session-*) s'est terminée proprement
# sans modification de configuration.
est_session_isolee_terminee() {
  local dir="$1"
  local marqueur="$dir/session-sans-config"
  est_session_isolee "$dir" || return 1
  [[ -f "$marqueur" && ! -L "$marqueur" ]] || return 1

  local ligne
  while IFS= read -r ligne || [[ -n "$ligne" ]]; do
    if [[ "$ligne" == "statut=session_sans_changement_config" ]]; then
      return 0
    fi
  done < "$marqueur"
  return 1
}

# Liste les sauvegardes disponibles dans BACKUP_ROOT (lecture seule).
lister_sauvegardes() {
  if [[ ! -d "$BACKUP_ROOT" ]]; then
    log_info "Aucun dossier de sauvegarde trouvé dans $BACKUP_ROOT."
    return 0
  fi

  local count_backups=0 count_sessions=0 count_interrompues=0 candidate nom manifest format nb_lignes etat_sceau profil_sess
  for candidate in "$BACKUP_ROOT"/shell-*; do
    if [[ ! -d "$candidate" || -L "$candidate" ]]; then
      continue
    fi
    nom="$(basename -- "$candidate")"

    if est_session_sans_config "$candidate"; then
      profil_sess="$(_lire_profil_session "$candidate")"
      printf '  - %-30s | session     | fichiers:  0 | profil: %-12s | état: sans changement de config (non restaurable)\n' "$nom" "$profil_sess"
      count_sessions=$((count_sessions + 1))
      continue
    fi

    manifest="$candidate/manifest.tsv"
    if [[ ! -f "$manifest" ]]; then
      printf '  - %-30s [INCOMPLET : manifest.tsv absent]\n' "$nom"
      count_backups=$((count_backups + 1))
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
    count_backups=$((count_backups + 1))
  done

  for candidate in "$BACKUP_ROOT"/session-*; do
    if [[ ! -d "$candidate" || -L "$candidate" ]]; then
      continue
    fi
    nom="$(basename -- "$candidate")"
    profil_sess="$(_lire_profil_session "$candidate")"
    if est_session_isolee_terminee "$candidate"; then
      printf '  - %-30s | session     | fichiers:  0 | profil: %-12s | état: sans changement de config (non restaurable)\n' "$nom" "$profil_sess"
      count_sessions=$((count_sessions + 1))
    else
      printf '  - %-30s | session     | fichiers:  0 | profil: %-12s | état: interrompue avant config (non restaurable)\n' "$nom" "$profil_sess"
      count_interrompues=$((count_interrompues + 1))
    fi
  done

  if [[ $((count_backups + count_sessions + count_interrompues)) -eq 0 ]]; then
    log_info "Aucune sauvegarde shell-* trouvée dans $BACKUP_ROOT."
  elif [[ "$count_interrompues" -gt 0 ]]; then
    log_info "Total : $count_backups sauvegarde(s) restaurable(s), $count_sessions session(s) sans changement de config, $count_interrompues session(s) interrompue(s) avant config dans $BACKUP_ROOT."
  else
    log_info "Total : $count_backups sauvegarde(s) restaurable(s), $count_sessions session(s) sans changement de config dans $BACKUP_ROOT."
  fi
}
