# ==============================================================================
# Bibliothèque : scripts/lib/homebrew.inc
# Objectif     : Gestion contrôlée et transparente de Homebrew :
#                  - Source unique via scripts/lib/inventaire.inc
#                  - Préservation des 3 groupes : Brewfile, Brewfile.ia, Brewfile.apps
#                  - 4 modes : manquants | maj | selection | ignorer
#                  - Prévention des mises à jour globales involontaires
#                    (HOMEBREW_NO_AUTO_UPDATE=1 par défaut pour les installations)
#                  - Distinction claire des états (présent, à installer, MAJ dispo,
#                    ignoré, vérification impossible, échec)
#                  - Préservation absolue des logiciels préexistants
# Compatibilité: macOS Bash 3.2+, set -euo pipefail.
# ==============================================================================

INSTALLED_FORMULAS=""
INSTALLED_CASKS=""
OUTDATED_FORMULAS=""
OUTDATED_CASKS=""
BREW_ETAT_CHARGE=0

# Charge les listes Homebrew en distinguant une erreur réelle d'une liste vide.
charger_etat_homebrew() {
  local charger_outdated="${1:-0}"

  if ! command -v brew >/dev/null 2>&1; then
    log_error "Homebrew introuvable dans le PATH."
    return 1
  fi

  if ! INSTALLED_FORMULAS="$(brew list --formula -1)"; then
    log_error "Vérification impossible : échec de 'brew list --formula -1'."
    return 1
  fi

  if ! INSTALLED_CASKS="$(brew list --cask -1)"; then
    log_error "Vérification impossible : échec de 'brew list --cask -1'."
    return 1
  fi

  if [[ "$charger_outdated" -eq 1 ]]; then
    if ! OUTDATED_FORMULAS="$(brew outdated --formula --quiet)"; then
      log_error "Vérification impossible : échec de 'brew outdated --formula --quiet'."
      return 1
    fi
    if ! OUTDATED_CASKS="$(brew outdated --cask --quiet)"; then
      log_warn "Vérification des casks obsolètes impossible ('brew outdated --cask --quiet')."
      OUTDATED_CASKS=""
    fi
  fi

  BREW_ETAT_CHARGE=1
  return 0
}

# Informe l'utilisateur des effets indirects documentés par Homebrew.
afficher_note_effets_homebrew() {
  log_info "Note Homebrew : l'installation ou la mise à jour d'une formule peut aussi"
  log_info "  installer ou actualiser ses dépendances partagées. HOMEBREW_NO_AUTO_UPDATE=1"
  log_info "  est utilisé lors des installations ciblées pour éviter une mise à jour globale implicite."
}

# Installe une formule ou un cask ciblé sans mise à jour automatique globale.
_installer_paquet_brew() {
  local type_paquet="$1" # formula | cask
  local nom="$2"
  local backup_dir="${3:-}"

  if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ "$type_paquet" == "cask" ]]; then
      log_info "[SIMULATION] HOMEBREW_NO_AUTO_UPDATE=1 brew install --cask $nom"
    else
      log_info "[SIMULATION] HOMEBREW_NO_AUTO_UPDATE=1 brew install $nom"
    fi
    RPT_BREW_TO_INSTALL=$((RPT_BREW_TO_INSTALL + 1))
    return 0
  fi

  local rc=0
  if [[ "$type_paquet" == "cask" ]]; then
    HOMEBREW_NO_AUTO_UPDATE=1 brew install --cask "$nom" || rc=$?
  else
    HOMEBREW_NO_AUTO_UPDATE=1 brew install "$nom" || rc=$?
  fi

  if [[ "$rc" -ne 0 ]]; then
    log_error "Installation échouée ($type_paquet) : $nom (code $rc)"
    RPT_BREW_FAILED=$((RPT_BREW_FAILED + 1))
    return 1
  fi

  log_ok "Installé ($type_paquet) : $nom"
  RPT_BREW_INSTALLED=$((RPT_BREW_INSTALLED + 1))
  if [[ -n "$backup_dir" ]] && declare -F enregistrer_ajouts_session >/dev/null 2>&1; then
    enregistrer_ajouts_session "$backup_dir" "brew_${type_paquet}" "$nom"
  fi
  return 0
}

# Met à jour une formule ciblée uniquement.
_maj_paquet_brew() {
  local type_paquet="$1"
  local nom="$2"

  if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ "$type_paquet" == "cask" ]]; then
      log_info "[SIMULATION] HOMEBREW_NO_AUTO_UPDATE=1 brew upgrade --cask $nom"
    else
      log_info "[SIMULATION] HOMEBREW_NO_AUTO_UPDATE=1 brew upgrade $nom"
    fi
    RPT_BREW_OUTDATED=$((RPT_BREW_OUTDATED + 1))
    return 0
  fi

  local rc=0
  if [[ "$type_paquet" == "cask" ]]; then
    HOMEBREW_NO_AUTO_UPDATE=1 brew upgrade --cask "$nom" || rc=$?
  else
    HOMEBREW_NO_AUTO_UPDATE=1 brew upgrade "$nom" || rc=$?
  fi

  if [[ "$rc" -ne 0 ]]; then
    log_error "Mise à jour échouée ($type_paquet) : $nom (code $rc)"
    RPT_BREW_FAILED=$((RPT_BREW_FAILED + 1))
    return 1
  fi

  log_ok "Mis à jour ($type_paquet) : $nom"
  RPT_BREW_UPGRADED=$((RPT_BREW_UPGRADED + 1))
  return 0
}

# Traite un Brewfile selon le mode choisi :
#   manquants | maj | selection | ignorer
# Arguments :
#   $1 : chemin Brewfile
#   $2 : mode (manquants|maj|selection|ignorer)
#   $3 : inclure_formules (0 ou 1, défaut 1)
#   $4 : inclure_casks (0 ou 1, défaut 0)
#   $5 : backup_dir (optionnel)
traiter_brewfile() {
  local fichier="$1"
  local mode="${2:-manquants}"
  local inclure_formules="${3:-1}"
  local inclure_casks="${4:-0}"
  local backup_dir="${5:-}"

  if [[ "$mode" == "ignorer" ]]; then
    log_info "Homebrew ignoré pour $fichier."
    return 0
  fi

  if [[ "$inclure_formules" -eq 0 && "$inclure_casks" -eq 0 ]]; then
    return 0
  fi

  lire_brewfile "$fichier" || return 1

  if [[ "$DRY_RUN" -eq 1 && "${BREW_DISPONIBLE:-1}" -eq 0 ]]; then
    local paquet chemin_app
    log_warn "Inventaire indicatif de $fichier : présence et mises à jour non vérifiables."
    if [[ "$inclure_formules" -eq 1 && "${#BREW_FORMULAS[@]}" -gt 0 ]]; then
      for paquet in "${BREW_FORMULAS[@]}"; do
        log_info "[SIMULATION] Formule à vérifier ($mode) : $paquet"
      done
    fi
    if [[ "$inclure_casks" -eq 1 && "${#BREW_CASKS[@]}" -gt 0 ]]; then
      for paquet in "${BREW_CASKS[@]}"; do
        if chemin_app="$(detecter_app_hors_brew "$paquet")"; then
          log_warn "Application présente hors Homebrew ($paquet) : $chemin_app — conservée sans installation automatique."
          RPT_BREW_SKIPPED=$((RPT_BREW_SKIPPED + 1))
        else
          log_info "[SIMULATION] Cask à vérifier ($mode) : $paquet"
        fi
      done
    fi
    return 0
  fi

  if [[ "$BREW_ETAT_CHARGE" -eq 0 ]]; then
    local besoin_outdated=0
    if [[ "$mode" == "maj" ]]; then
      besoin_outdated=1
    fi
    charger_etat_homebrew "$besoin_outdated" || return 1
  fi

  local erreurs=0
  local count_f="${#BREW_FORMULAS[@]}"
  local count_c="${#BREW_CASKS[@]}"
  local i nom rep

  # --- Traitement des formules (si activé) ---
  if [[ "$inclure_formules" -eq 1 && "$count_f" -gt 0 ]]; then
    for ((i = 0; i < count_f; i++)); do
      nom="${BREW_FORMULAS[i]}"
      if contient_element "$INSTALLED_FORMULAS" "$nom"; then
        RPT_BREW_PRESENT=$((RPT_BREW_PRESENT + 1))
        if [[ "$mode" == "maj" ]]; then
          if contient_element "$OUTDATED_FORMULAS" "$nom"; then
            log_info "Mise à jour disponible (formule) : $nom"
            _maj_paquet_brew "formula" "$nom" || erreurs=$((erreurs + 1))
          else
            log_ok "Déjà à jour (formule) : $nom"
          fi
        else
          log_ok "Déjà installé (formule) : $nom"
        fi
      else
        if [[ "$mode" == "maj" ]]; then
          log_info "Absent (ignoré en mode mise à jour) : $nom"
          RPT_BREW_SKIPPED=$((RPT_BREW_SKIPPED + 1))
        elif [[ "$mode" == "selection" ]]; then
          if [[ -t 0 ]]; then
            if rep="$(lire_reponse "  Installer la formule '$nom' ? [o/N] : ")" && [[ "$rep" == "o" || "$rep" == "O" ]]; then
              _installer_paquet_brew "formula" "$nom" "$backup_dir" || erreurs=$((erreurs + 1))
            else
              log_info "Ignoré par sélection : $nom"
              RPT_BREW_SKIPPED=$((RPT_BREW_SKIPPED + 1))
            fi
          else
            log_warn "Mode sélection non interactif : '$nom' ignoré par prudence."
            RPT_BREW_SKIPPED=$((RPT_BREW_SKIPPED + 1))
          fi
        else
          log_info "À installer (formule) : $nom"
          _installer_paquet_brew "formula" "$nom" "$backup_dir" || erreurs=$((erreurs + 1))
        fi
      fi
    done
  fi

  # --- Traitement des casks (si activé) ---
  if [[ "$inclure_casks" -eq 1 && "$count_c" -gt 0 ]]; then
    local chemin_app
    for ((i = 0; i < count_c; i++)); do
      nom="${BREW_CASKS[i]}"
      if contient_element "$INSTALLED_CASKS" "$nom"; then
        RPT_BREW_PRESENT=$((RPT_BREW_PRESENT + 1))
        if [[ "$mode" == "maj" ]]; then
          if contient_element "$OUTDATED_CASKS" "$nom"; then
            log_info "Mise à jour disponible (cask) : $nom"
            _maj_paquet_brew "cask" "$nom" || erreurs=$((erreurs + 1))
          else
            log_ok "Déjà à jour (cask) : $nom"
          fi
        else
          log_ok "Déjà installé (cask) : $nom"
        fi
      elif chemin_app="$(detecter_app_hors_brew "$nom")"; then
        if [[ "$mode" == "maj" ]]; then
          log_warn "Application présente hors Homebrew ($nom) : $chemin_app (ignorée en mode mise à jour)."
          RPT_BREW_SKIPPED=$((RPT_BREW_SKIPPED + 1))
        elif [[ "$DRY_RUN" -eq 1 ]]; then
          log_warn "Application présente hors Homebrew ($nom) : $chemin_app"
          log_info "[SIMULATION] Application existante conservée sans installation Homebrew automatique ($nom)."
          RPT_BREW_SKIPPED=$((RPT_BREW_SKIPPED + 1))
        elif [[ -t 0 ]]; then
          log_warn "Application présente hors Homebrew ($nom) : $chemin_app"
          if rep="$(lire_reponse "  Conserver l'application existante '$nom' ou installer quand même via Homebrew ? Installer [o/N] : ")" && [[ "$rep" == "o" || "$rep" == "O" ]]; then
            _installer_paquet_brew "cask" "$nom" "$backup_dir" || erreurs=$((erreurs + 1))
          else
            log_info "Application existante conservée (hors Homebrew) : $nom ($chemin_app)"
            RPT_BREW_SKIPPED=$((RPT_BREW_SKIPPED + 1))
          fi
        else
          log_warn "Application présente hors Homebrew ($nom) : $chemin_app — conservée (mode non interactif)."
          RPT_BREW_SKIPPED=$((RPT_BREW_SKIPPED + 1))
        fi
      else
        if [[ "$mode" == "maj" ]]; then
          log_info "Cask absent (ignoré en mode mise à jour) : $nom"
          RPT_BREW_SKIPPED=$((RPT_BREW_SKIPPED + 1))
        elif [[ "$mode" == "selection" ]]; then
          if [[ -t 0 ]]; then
            if rep="$(lire_reponse "  Installer l'application (cask) '$nom' ? [o/N] : ")" && [[ "$rep" == "o" || "$rep" == "O" ]]; then
              _installer_paquet_brew "cask" "$nom" "$backup_dir" || erreurs=$((erreurs + 1))
            else
              log_info "Ignoré par sélection : $nom"
              RPT_BREW_SKIPPED=$((RPT_BREW_SKIPPED + 1))
            fi
          else
            log_warn "Mode sélection non interactif : '$nom' ignoré par prudence."
            RPT_BREW_SKIPPED=$((RPT_BREW_SKIPPED + 1))
          fi
        else
          log_info "À installer (cask) : $nom"
          _installer_paquet_brew "cask" "$nom" "$backup_dir" || erreurs=$((erreurs + 1))
        fi
      fi
    done
  fi

  if [[ "$erreurs" -gt 0 ]]; then
    return 1
  fi
  return 0
}
