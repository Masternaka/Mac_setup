# ==============================================================================
# Bibliothèque : scripts/lib/diagnostic.inc
# Objectif     : Diagnostic complet et centralisé (--status / --check) avant
#                toute modification réelle. Strictement en lecture seule.
# Compatibilité: macOS Bash 3.2+, set -euo pipefail.
# ==============================================================================

DIAG_CRITIQUE=0
DIAG_AVERTISSEMENTS=0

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

# Vérifie si un dossier parent ou cible est accessible en écriture sans rien créer.
# Usage : verifier_acces_ecriture_potentiel <chemin> <etiquette> [dossier|fichier]
verifier_acces_ecriture_potentiel() {
  local chemin="$1"
  local etiquette="$2"
  local type_cible="${3:-dossier}"
  local courant="$chemin"

  if [[ "$type_cible" == "fichier" ]]; then
    courant="$(dirname -- "$chemin")"
  fi

  while [[ "$courant" != "/" && "$courant" != "." && ! -e "$courant" ]]; do
    courant="$(dirname -- "$courant")"
  done

  if [[ -L "$chemin" ]]; then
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

# Diagnostic complet (lecture seule).
# Arguments optionnels :
#   $1 : besoin_brew (1 ou 0, défaut 1)
#   $2 : besoin_git  (1 ou 0, défaut 1)
#   $3 : besoin_configs (1 ou 0, défaut 1)
executer_diagnostic_complet() {
  local besoin_brew="${1:-1}"
  local besoin_git="${2:-1}"
  local besoin_configs="${3:-1}"

  DIAG_CRITIQUE=0
  DIAG_AVERTISSEMENTS=0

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

  # 4. Homebrew
  if command -v brew >/dev/null 2>&1; then
    local brew_path brew_prefix
    brew_path="$(command -v brew)"
    brew_prefix="$(brew --prefix 2>/dev/null || echo 'inconnu')"
    _diag_ok "Homebrew détecté : $brew_path (préfixe : $brew_prefix)"
    local arch_raw
    arch_raw="$(uname -m 2>/dev/null || echo '')"
    if [[ "$arch_raw" == "arm64" && "$brew_prefix" == "/usr/local" ]]; then
      _diag_warn "Homebrew utilise /usr/local sur Apple Silicon (mode Rosetta). /opt/homebrew est recommandé."
    fi
  else
    if [[ "$besoin_brew" -eq 1 ]]; then
      _diag_err "Homebrew est absent du PATH (requis par les composants sélectionnés)."
    else
      _diag_info "Homebrew absent (non requis car ignoré dans cette sélection)."
    fi
  fi

  # 5. Git
  if command -v git >/dev/null 2>&1; then
    _diag_ok "Git détecté : $(command -v git) ($(git --version 2>/dev/null || echo ''))"
  else
    if [[ "$besoin_git" -eq 1 ]]; then
      _diag_err "Git est absent du PATH (requis pour Oh My Zsh et les plugins Zsh)."
    else
      _diag_info "Git absent (non requis dans cette sélection)."
    fi
  fi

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
    local entree src
    for entree in "${CONFIG_FILES_INVENTAIRE[@]}"; do
      IFS='|' read -r src _ _ <<< "$entree"
      if [[ ! -f "$CONFIG_DIR/$src" || -L "$CONFIG_DIR/$src" ]]; then
        _diag_err "Fichier source manquant ou lien invalide dans le projet : $CONFIG_DIR/$src"
      fi
    done
    _diag_ok "Fichiers sources du projet vérifiés dans $CONFIG_DIR"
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
  fi

  # 8. Dossiers de destination, permissions et liens symboliques parents
  if [[ -L "$BACKUP_ROOT" ]]; then
    _diag_err "Le dossier de sauvegardes est un lien symbolique (refusé) : $BACKUP_ROOT"
  else
    verifier_acces_ecriture_potentiel "$BACKUP_ROOT" "Dossier de sauvegardes ($BACKUP_ROOT)" || true
  fi

  if [[ -L "$HOME/.config" ]]; then
    _diag_err "Le dossier parent ~/.config est un lien symbolique (refusé par sécurité)."
  else
    verifier_acces_ecriture_potentiel "$HOME/.config" "Dossier ~/.config" || true
  fi

  # 9. État des dépôts Git (Oh My Zsh + plugins)
  local g_entree g_nom g_type g_sent g_dir
  for g_entree in "${GIT_REPOS_INVENTAIRE[@]}"; do
    IFS='|' read -r g_nom _ g_type _ g_sent <<< "$g_entree"
    g_dir="$(resoudre_chemin_repo "$g_nom" "$g_type")"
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
    local c_entree c_src c_rel c_dest
    for c_entree in "${CONFIG_FILES_INVENTAIRE[@]}"; do
      IFS='|' read -r c_src c_rel _ <<< "$c_entree"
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
  echo ""
  if [[ "$DIAG_CRITIQUE" -gt 0 ]]; then
    log_error "Diagnostic terminé : $DIAG_CRITIQUE erreur(s) critique(s), $DIAG_AVERTISSEMENTS avertissement(s)."
    return 1
  else
    log_ok "Diagnostic terminé : aucune erreur critique ($DIAG_AVERTISSEMENTS avertissement(s))."
    return 0
  fi
}
