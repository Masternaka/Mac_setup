# ==============================================================================
# Bibliothèque : scripts/lib/git-plugins.inc
# Objectif     : Installation et mise à jour sécurisées d'Oh My Zsh et des
#                plugins Zsh externes depuis l'inventaire commun.
# Sécurité     :
#   - Vérification de l'URL distante officielle (normalisation .git / slash)
#   - Vérification de la branche courante et de la branche suivie (upstream)
#   - Vérification de l'absence de modifications locales
#   - Détection des dépôts incomplets (sentinelle manquante ou .git absent)
#   - Mise à jour uniquement avec --ff-only
#   - Enregistrement de la révision précédente et de la nouvelle révision
#   - Mécanisme facultatif de verrouillage par commit (config/plugins-lock.tsv)
#   - Aucun curl | bash ou équivalent
# Compatibilité: macOS Bash 3.2+, set -euo pipefail.
# ==============================================================================

# Normalise une URL Git HTTPS pour comparaison (retire .git final et / final).
normaliser_url_git() {
  local url="$1"
  url="${url%/}"
  url="${url%.git}"
  printf '%s' "$url"
}

# Installe un dépôt Git de l'inventaire s'il est absent.
installer_repo_git_securise() {
  local nom="$1"
  local url_officielle="$2"
  local dest="$3"
  local branche="$4"
  local sentinelle="$5"
  local backup_dir="${6:-}"

  local rev_verrou=""
  if ! rev_verrou="$(lire_revision_verrouillee "$nom")"; then
    return 1
  fi

  if [[ -f "$dest/$sentinelle" ]]; then
    if [[ ! -d "$dest/.git" ]]; then
      log_warn "$nom présent mais sans métadonnées .git (vérification de provenance impossible) : $dest"
      RPT_PLUGINS_SKIPPED=$((RPT_PLUGINS_SKIPPED + 1))
      return 0
    fi
    if [[ "$DRY_RUN" -eq 1 && "${GIT_DISPONIBLE:-1}" -eq 0 ]]; then
      log_warn "[SIMULATION] $nom présent, révision non vérifiable sans Git."
      return 0
    fi
    local rev_actuelle
    rev_actuelle="$(GIT_OPTIONAL_LOCKS=0 git -C "$dest" rev-parse --short HEAD 2>/dev/null || echo 'inconnu')"
    log_ok "Déjà installé : $nom ($rev_actuelle)"
    RPT_PLUGINS_OK=$((RPT_PLUGINS_OK + 1))
    return 0
  fi

  if [[ -e "$dest" ]]; then
    log_error "Dossier $nom existant mais incomplet ($sentinelle absent) : $dest"
    log_info "Vérifie ou déplace ce dossier manuellement avant de relancer."
    return 1
  fi

  local parent_dir
  parent_dir="$(dirname -- "$dest")"
  if [[ -L "$parent_dir" ]]; then
    log_error "Dossier parent lié refusé pour $nom : $parent_dir"
    return 1
  fi

  run mkdir -p "$parent_dir"

  if [[ -n "$rev_verrou" ]]; then
    log_info "Clonage de $nom (révision verrouillée : ${rev_verrou:0:12}) dans $dest"
    if [[ "$DRY_RUN" -eq 1 ]]; then
      log_info "[SIMULATION] git clone --branch $branche $url_officielle $dest"
      log_info "[SIMULATION] git -C $dest checkout --detach $rev_verrou"
      RPT_PLUGINS_TO_DO=$((RPT_PLUGINS_TO_DO + 1))
      return 0
    fi
    if ! git clone --branch "$branche" "$url_officielle" "$dest"; then
      log_error "Échec du clonage de $nom depuis $url_officielle"
      return 1
    fi
    if ! git -C "$dest" checkout --detach "$rev_verrou"; then
      log_error "Révision verrouillée introuvable pour $nom : $rev_verrou"
      return 1
    fi
  else
    log_info "Clonage de $nom (branche $branche) dans $dest"
    if [[ "$DRY_RUN" -eq 1 ]]; then
      log_info "[SIMULATION] git clone --depth=1 --branch $branche $url_officielle $dest"
      RPT_PLUGINS_TO_DO=$((RPT_PLUGINS_TO_DO + 1))
      return 0
    fi
    if ! git clone --depth=1 --branch "$branche" "$url_officielle" "$dest"; then
      log_error "Échec du clonage de $nom depuis $url_officielle"
      return 1
    fi
  fi

  if [[ ! -f "$dest/$sentinelle" ]]; then
    log_error "Installation de $nom incomplète après clonage ($sentinelle absent)."
    return 1
  fi

  local rev_nouvelle
  rev_nouvelle="$(GIT_OPTIONAL_LOCKS=0 git -C "$dest" rev-parse HEAD 2>/dev/null || echo 'inconnu')"
  log_ok "Installé : $nom (${rev_nouvelle:0:12})"
  RPT_PLUGINS_UPDATED=$((RPT_PLUGINS_UPDATED + 1))
  if [[ -n "$backup_dir" ]] && declare -F enregistrer_ajouts_session >/dev/null 2>&1; then
    enregistrer_ajouts_session "$backup_dir" "git_repo" "$nom:$rev_nouvelle"
  fi
  return 0
}

# Vérifie l'intégrité et la provenance d'un dépôt Git avant mise à jour.
# Met à jour uniquement avec --ff-only.
mettre_a_jour_repo_git_securise() {
  local nom="$1"
  local url_officielle="$2"
  local dest="$3"
  local branche_attendue="$4"
  local sentinelle="$5"

  if [[ ! -d "$dest" ]]; then
    log_warn "$nom absent (ignoré) : $dest"
    RPT_PLUGINS_SKIPPED=$((RPT_PLUGINS_SKIPPED + 1))
    return 0
  fi

  if [[ -L "$dest" ]]; then
    log_error "$nom est un lien symbolique (mise à jour refusée par sécurité) : $dest"
    return 1
  fi

  if [[ ! -d "$dest/.git" ]]; then
    log_warn "$nom n'est pas un dépôt Git (ignoré) : $dest"
    RPT_PLUGINS_SKIPPED=$((RPT_PLUGINS_SKIPPED + 1))
    return 0
  fi

  if [[ ! -f "$dest/$sentinelle" ]]; then
    log_error "Dépôt $nom incomplet ($sentinelle absent) : $dest. Mise à jour refusée."
    return 1
  fi

  # 1. Vérifier la provenance (URL distante origin)
  local url_reelle
  if ! url_reelle="$(GIT_OPTIONAL_LOCKS=0 git -C "$dest" remote get-url origin 2>/dev/null)"; then
    log_error "Impossible de lire l'URL distante 'origin' pour $nom ($dest). Mise à jour refusée."
    return 1
  fi

  local norm_attendue norm_reelle
  norm_attendue="$(normaliser_url_git "$url_officielle")"
  norm_reelle="$(normaliser_url_git "$url_reelle")"
  if [[ "$norm_reelle" != "$norm_attendue" ]]; then
    log_error "Provenance Git inattendue pour $nom !"
    log_error "  Attendu : $url_officielle"
    log_error "  Trouvé  : $url_reelle"
    log_error "Mise à jour refusée par sécurité."
    return 1
  fi

  # 2. Vérifier l'absence de modifications locales
  local modifications
  if ! modifications="$(GIT_OPTIONAL_LOCKS=0 git -C "$dest" status --porcelain)"; then
    log_error "Impossible de vérifier l'état Git de $nom ($dest)."
    return 1
  fi
  if [[ -n "$modifications" ]]; then
    log_warn "$nom contient des modifications locales (ignoré par sécurité) : $dest"
    RPT_PLUGINS_SKIPPED=$((RPT_PLUGINS_SKIPPED + 1))
    return 0
  fi

  # 3. Vérifier si une révision verrouillée est définie
  local rev_verrou=""
  if ! rev_verrou="$(lire_revision_verrouillee "$nom")"; then
    return 1
  fi

  local rev_avant
  if ! rev_avant="$(GIT_OPTIONAL_LOCKS=0 git -C "$dest" rev-parse HEAD 2>/dev/null)"; then
    log_error "Impossible de lire la révision HEAD pour $nom."
    return 1
  fi

  if [[ -n "$rev_verrou" ]]; then
    if [[ "$rev_avant" == "$rev_verrou" ]]; then
      log_ok "$nom est déjà sur la révision verrouillée (${rev_verrou:0:12})."
      RPT_PLUGINS_OK=$((RPT_PLUGINS_OK + 1))
      return 0
    fi
    log_info "Alignement de $nom sur la révision verrouillée (${rev_avant:0:12} -> ${rev_verrou:0:12})"
    if [[ "$DRY_RUN" -eq 1 ]]; then
      log_info "[SIMULATION] git -C $dest fetch origin"
      log_info "[SIMULATION] git -C $dest checkout --detach $rev_verrou"
      RPT_PLUGINS_TO_DO=$((RPT_PLUGINS_TO_DO + 1))
      return 0
    fi
    if ! git -C "$dest" fetch origin || ! git -C "$dest" checkout --detach "$rev_verrou"; then
      log_error "Impossible d'aligner $nom sur la révision verrouillée $rev_verrou."
      return 1
    fi
    log_ok "$nom aligné : ${rev_avant:0:12} -> ${rev_verrou:0:12}"
    RPT_PLUGINS_UPDATED=$((RPT_PLUGINS_UPDATED + 1))
    return 0
  fi

  # 4. Vérifier la branche courante
  local branche_reelle
  branche_reelle="$(GIT_OPTIONAL_LOCKS=0 git -C "$dest" symbolic-ref --short HEAD 2>/dev/null || echo '')"
  if [[ -z "$branche_reelle" ]]; then
    log_warn "$nom est en état HEAD détaché (ignoré par sécurité) : $dest"
    RPT_PLUGINS_SKIPPED=$((RPT_PLUGINS_SKIPPED + 1))
    return 0
  fi
  if [[ "$branche_reelle" != "$branche_attendue" ]]; then
    log_error "Branche inattendue pour $nom : '$branche_reelle' (attendu : '$branche_attendue'). Mise à jour refusée."
    return 1
  fi

  # 5. Vérifier la branche suivie (upstream)
  local upstream
  upstream="$(GIT_OPTIONAL_LOCKS=0 git -C "$dest" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || echo '')"
  if [[ "$upstream" != "origin/$branche_attendue" ]]; then
    log_error "Branche suivie (upstream) inattendue pour $nom : '${upstream:-aucune}' (attendu : 'origin/$branche_attendue')."
    return 1
  fi

  # 6. Mise à jour --ff-only
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_info "[SIMULATION] git -C $dest pull --ff-only origin $branche_attendue (révision actuelle : ${rev_avant:0:12})"
    RPT_PLUGINS_OK=$((RPT_PLUGINS_OK + 1))
    RPT_PLUGINS_TO_DO=$((RPT_PLUGINS_TO_DO + 1))
    return 0
  fi

  log_info "Mise à jour de $nom (révision actuelle : ${rev_avant:0:12})..."
  if ! git -C "$dest" pull --ff-only origin "$branche_attendue"; then
    log_error "Échec de la mise à jour --ff-only pour $nom."
    return 1
  fi

  local rev_apres
  rev_apres="$(GIT_OPTIONAL_LOCKS=0 git -C "$dest" rev-parse HEAD 2>/dev/null || echo 'inconnu')"
  if [[ "$rev_avant" == "$rev_apres" ]]; then
    log_ok "$nom déjà à jour (${rev_apres:0:12})"
    RPT_PLUGINS_OK=$((RPT_PLUGINS_OK + 1))
  else
    log_ok "$nom mis à jour : ${rev_avant:0:12} -> ${rev_apres:0:12}"
    RPT_PLUGINS_UPDATED=$((RPT_PLUGINS_UPDATED + 1))
  fi
  return 0
}
