#!/usr/bin/env bash
# ==============================================================================
# Script      : setup-shell.sh
# Objectif    : Installer les outils CLI modernes (Starship, zoxide, fzf, eza,
#               bat, ripgrep, fd, git-delta, lazygit, tlrc, yazi), Oh My Zsh et
#               les plugins Zsh, puis déployer les configurations Zsh, Starship
#               et Ghostty (thème Catppuccin Mocha).
#
# Cible       : macOS (Apple Silicon et Intel), compatible Bash 3.2+.
# Prérequis   : Homebrew et Git déjà installés ; Ghostty et JetBrainsMono Nerd
#               Font déjà installés pour le rendu des icônes.
#
# Options     :
#   --dry-run   Mode simulation par défaut (affiche les actions sans rien modifier)
#   --apply     Applique réellement les installations et copies de configuration
#   --status    Affiche l'état actuel des outils, plugins et fichiers (lecture seule)
#   -h, --help  Affiche cette aide
#
# Effets sur le système (uniquement avec --apply) :
#   - Installe les formules Homebrew manquantes : starship, zoxide, fzf, eza,
#     bat, ripgrep, fd, git-delta, lazygit, tlrc, yazi, jq, poppler, sevenzip,
#     ffmpeg, imagemagick
#   - Clone Oh My Zsh dans ~/.oh-my-zsh (si absent)
#   - Clone fzf-tab, zsh-completions, zsh-autosuggestions,
#     zsh-syntax-highlighting et zsh-history-substring-search dans
#     ~/.oh-my-zsh/custom/plugins/ (si absents)
#   - Installe les thèmes (flavors) Yazi Catppuccin Mocha et Latte via 'ya'
#   - Sauvegarde les fichiers existants dans ~/.mac-setup-backups/shell-<horodatage>/
#   - Copie les fichiers livrables vers :
#       * ~/.zshrc
#       * ~/.config/starship.toml
#       * ~/.config/starship-latte.toml
#       * ~/.config/ghostty/config
#       * ~/.config/yazi/yazi.toml
#       * ~/.config/yazi/keymap.toml
#       * ~/.config/yazi/theme.toml
#       * ~/.config/bat/config
#
# Retour arrière :
#   Exécuter le script de restauration (simulation par défaut) :
#     bash rollback/rollback-shell.sh --dry-run
#     bash rollback/rollback-shell.sh --apply
# ==============================================================================

set -euo pipefail

# --- Constantes et chemins ---
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CONFIG_DIR="$PROJECT_DIR/config"

OH_MY_ZSH_DIR="$HOME/.oh-my-zsh"
ZSH_CUSTOM_DIR="${ZSH_CUSTOM:-$OH_MY_ZSH_DIR/custom}"
BACKUP_ROOT="$HOME/.mac-setup-backups"
TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
BACKUP_DIR="$BACKUP_ROOT/shell-$TIMESTAMP"
BACKUP_CREATED=0

GHOSTTY_MACOS_ALT_DIR="$HOME/Library/Application Support/com.mitchellh.ghostty"
YAZI_FLAVORS_DIR="$HOME/.config/yazi/flavors"

BREW_FORMULAS=(
  "starship"
  "zoxide"
  "fzf"
  "eza"
  "bat"
  "ripgrep"
  "fd"
  "git-delta"
  "lazygit"
  "tlrc"
  "yazi"
  "jq"
  "poppler"
  "sevenzip"
  "ffmpeg"
  "imagemagick"
)

# --- Modes d'exécution ---
DRY_RUN=1
SEEN_DRY_RUN=0
SEEN_APPLY=0
MODE_STATUS=0

# --- Couleurs (désactivées hors terminal) ---
if [[ -t 1 ]]; then
  C_RESET=$'\033[0m'
  C_BLUE=$'\033[0;34m'
  C_GREEN=$'\033[0;32m'
  C_YELLOW=$'\033[0;33m'
  C_RED=$'\033[0;31m'
else
  C_RESET=""
  C_BLUE=""
  C_GREEN=""
  C_YELLOW=""
  C_RED=""
fi

# --- Journalisation ---
log_info() {
  printf '%s[INFO]%s %s\n' "$C_BLUE" "$C_RESET" "$*"
}

log_ok() {
  printf '%s[OK]%s %s\n' "$C_GREEN" "$C_RESET" "$*"
}

log_warn() {
  printf '%s[WARN]%s %s\n' "$C_YELLOW" "$C_RESET" "$*"
}

log_error() {
  printf '%s[ERREUR]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2
}

# --- Enveloppe d'exécution ---
run() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_info "[SIMULATION] $*"
  else
    "$@"
  fi
}

# --- Aide ---
usage() {
  cat <<'EOF'
Usage : bash scripts/setup-shell.sh [OPTIONS]

Installe les outils CLI modernes, Oh My Zsh, les plugins Zsh et déploie les
configurations Zsh, Starship et Ghostty (thème Catppuccin Mocha).

Par défaut, le script s'exécute en mode simulation (--dry-run) et ne modifie rien.

Options :
  --dry-run    Affiche les actions prévues sans rien modifier (défaut)
  --apply      Applique réellement les installations et copies de configuration
  --status     Affiche l'état actuel des outils, plugins et fichiers (lecture seule)
  -h, --help   Affiche cette aide

Exemples :
  bash scripts/setup-shell.sh
  bash scripts/setup-shell.sh --status
  bash scripts/setup-shell.sh --apply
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
      --status)
        MODE_STATUS=1
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        log_error "Option inconnue : $1"
        usage >&2
        exit 2
        ;;
    esac
    shift
  done

  if [[ "$SEEN_DRY_RUN" -eq 1 && "$SEEN_APPLY" -eq 1 ]]; then
    log_error "Les options --dry-run et --apply sont incompatibles."
    exit 2
  fi

  if [[ "$MODE_STATUS" -eq 1 && "$SEEN_APPLY" -eq 1 ]]; then
    log_error "Les options --status et --apply sont incompatibles."
    exit 2
  fi
}

# --- Vérification des prérequis ---
check_prerequisites() {
  local missing=0

  if [[ -z "${HOME:-}" || ! -d "$HOME" ]]; then
    log_error "Variable HOME invalide ou dossier utilisateur introuvable."
    exit 1
  fi

  if ! command -v brew >/dev/null 2>&1; then
    log_error "Homebrew n'est pas détecté dans le PATH."
    log_info "Installe Homebrew manuellement depuis https://brew.sh puis relance le script."
    missing=1
  else
    log_ok "Homebrew détecté : $(command -v brew)"
  fi

  if ! command -v git >/dev/null 2>&1; then
    log_error "Git n'est pas détecté dans le PATH."
    log_info "Installe les Command Line Tools (xcode-select --install) puis relance le script."
    missing=1
  else
    log_ok "Git détecté : $(command -v git)"
  fi

  local cfg
  for cfg in "zshrc" "starship.toml" "starship-latte.toml" "ghostty-config" "yazi/yazi.toml" "yazi/keymap.toml" "yazi/theme.toml" "bat/config"; do
    if [[ ! -f "$CONFIG_DIR/$cfg" ]]; then
      log_error "Fichier livrable manquant dans le projet : $CONFIG_DIR/$cfg"
      missing=1
    fi
  done

  if [[ "$missing" -ne 0 ]]; then
    exit 1
  fi
}

# --- Mode diagnostic (--status, lecture seule) ---
show_status() {
  log_info "=== Diagnostic de l'environnement (lecture seule) ==="

  local cmd
  for cmd in brew git zsh starship zoxide fzf eza bat rg fd delta lazygit tldr yazi jq pdftoppm 7zz ffmpeg magick; do
    if command -v "$cmd" >/dev/null 2>&1; then
      log_ok "Commande disponible : $cmd ($(command -v "$cmd"))"
    else
      log_warn "Commande absente    : $cmd"
    fi
  done

  if [[ -f "$OH_MY_ZSH_DIR/oh-my-zsh.sh" ]]; then
    log_ok "Oh My Zsh présent   : $OH_MY_ZSH_DIR"
  elif [[ -d "$OH_MY_ZSH_DIR" ]]; then
    log_warn "Dossier Oh My Zsh présent mais incomplet : $OH_MY_ZSH_DIR"
  else
    log_warn "Oh My Zsh absent    : $OH_MY_ZSH_DIR"
  fi

  check_plugin_status "fzf-tab" "fzf-tab.plugin.zsh"
  check_plugin_status "zsh-completions" "zsh-completions.plugin.zsh"
  check_plugin_status "zsh-autosuggestions" "zsh-autosuggestions.zsh"
  check_plugin_status "zsh-syntax-highlighting" "zsh-syntax-highlighting.zsh"
  check_plugin_status "zsh-history-substring-search" "zsh-history-substring-search.zsh"

  check_yazi_flavor_status "catppuccin-mocha"
  check_yazi_flavor_status "catppuccin-latte"

  check_config_status "$CONFIG_DIR/zshrc" "$HOME/.zshrc"
  check_config_status "$CONFIG_DIR/starship.toml" "$HOME/.config/starship.toml"
  check_config_status "$CONFIG_DIR/starship-latte.toml" "$HOME/.config/starship-latte.toml"
  check_config_status "$CONFIG_DIR/ghostty-config" "$HOME/.config/ghostty/config"
  check_config_status "$CONFIG_DIR/yazi/yazi.toml" "$HOME/.config/yazi/yazi.toml"
  check_config_status "$CONFIG_DIR/yazi/keymap.toml" "$HOME/.config/yazi/keymap.toml"
  check_config_status "$CONFIG_DIR/yazi/theme.toml" "$HOME/.config/yazi/theme.toml"
  check_config_status "$CONFIG_DIR/bat/config" "$HOME/.config/bat/config"

  warn_ghostty_macos_alt
}

check_yazi_flavor_status() {
  local flavor="$1"
  local fdir="$YAZI_FLAVORS_DIR/$flavor.yazi"

  if [[ -f "$fdir/flavor.toml" ]]; then
    log_ok "Flavor Yazi présent : $flavor"
  elif [[ -d "$fdir" ]]; then
    log_warn "Dossier flavor Yazi incomplet : $fdir (flavor.toml absent)"
  else
    log_warn "Flavor Yazi absent  : $flavor"
  fi
}

check_plugin_status() {
  local plugin="$1"
  local sentinel="$2"
  local pdir="$ZSH_CUSTOM_DIR/plugins/$plugin"

  if [[ -f "$pdir/$sentinel" ]]; then
    log_ok "Plugin Zsh présent  : $plugin"
  elif [[ -d "$pdir" ]]; then
    log_warn "Dossier plugin incomplet : $pdir ($sentinel absent)"
  else
    log_warn "Plugin Zsh absent   : $plugin"
  fi
}

warn_ghostty_macos_alt() {
  local alt_name
  for alt_name in "config" "config.ghostty"; do
    local alt_path="$GHOSTTY_MACOS_ALT_DIR/$alt_name"
    if [[ -s "$alt_path" ]]; then
      log_warn "Config Ghostty alternative non vide détectée (prioritaire sur macOS) : $alt_path"
    fi
  done
}

check_config_status() {
  local src="$1"
  local dest="$2"

  if [[ -L "$dest" ]]; then
    if [[ ! -e "$dest" ]]; then
      log_warn "Lien cassé          : $dest (sera sauvegardé puis remplacé)"
    else
      log_info "Lien symbolique     : $dest (sera sauvegardé puis remplacé par une copie)"
    fi
  elif [[ ! -e "$dest" ]]; then
    log_warn "Config absente      : $dest"
  elif [[ -d "$dest" ]]; then
    log_error "Dossier inattendu   : $dest (un fichier est attendu)"
  elif [[ -f "$src" ]] && cmp -s "$src" "$dest"; then
    log_ok "Config identique    : $dest"
  else
    log_info "Config différente   : $dest (sera sauvegardée avant remplacement)"
  fi
}

# --- Étape 1 : Formules Homebrew ---
install_brew_formulas() {
  log_info "=== 1. Outils CLI via Homebrew ==="
  local formula
  for formula in "${BREW_FORMULAS[@]}"; do
    if brew list --formula "$formula" >/dev/null 2>&1; then
      log_ok "Formule déjà installée : $formula"
    else
      log_info "Installation de la formule : $formula"
      run brew install "$formula"
    fi
  done
}

# --- Étape 2 : Oh My Zsh ---
install_oh_my_zsh() {
  log_info "=== 2. Oh My Zsh ==="
  if [[ -f "$OH_MY_ZSH_DIR/oh-my-zsh.sh" ]]; then
    log_ok "Oh My Zsh déjà installé : $OH_MY_ZSH_DIR"
    return 0
  fi

  if [[ -d "$OH_MY_ZSH_DIR" ]]; then
    log_error "Le dossier $OH_MY_ZSH_DIR existe déjà mais semble incomplet (oh-my-zsh.sh absent)."
    log_info "Vérifie ou déplace ce dossier manuellement avant de relancer le script."
    exit 1
  fi

  log_info "Clonage de Oh My Zsh dans $OH_MY_ZSH_DIR"
  run git clone --depth=1 https://github.com/ohmyzsh/ohmyzsh.git "$OH_MY_ZSH_DIR"
}

# --- Étape 3 : Plugins Zsh ---
install_zsh_plugin() {
  local name="$1"
  local repo_url="$2"
  local sentinel="$3"
  local target_dir="$ZSH_CUSTOM_DIR/plugins/$name"

  if [[ -f "$target_dir/$sentinel" ]]; then
    log_ok "Plugin déjà installé : $name"
    return 0
  fi

  if [[ -d "$target_dir" ]]; then
    log_error "Le dossier $target_dir existe déjà mais semble incomplet ($sentinel absent)."
    log_info "Vérifie ou déplace ce dossier manuellement avant de relancer le script."
    exit 1
  fi

  run mkdir -p "$ZSH_CUSTOM_DIR/plugins"
  log_info "Clonage du plugin $name dans $target_dir"
  run git clone --depth=1 "$repo_url" "$target_dir"
}

install_zsh_plugins() {
  log_info "=== 3. Plugins Zsh ==="
  install_zsh_plugin "fzf-tab" "https://github.com/Aloxaf/fzf-tab.git" "fzf-tab.plugin.zsh"
  install_zsh_plugin "zsh-completions" "https://github.com/zsh-users/zsh-completions.git" "zsh-completions.plugin.zsh"
  install_zsh_plugin "zsh-autosuggestions" "https://github.com/zsh-users/zsh-autosuggestions.git" "zsh-autosuggestions.zsh"
  install_zsh_plugin "zsh-syntax-highlighting" "https://github.com/zsh-users/zsh-syntax-highlighting.git" "zsh-syntax-highlighting.zsh"
  install_zsh_plugin "zsh-history-substring-search" "https://github.com/zsh-users/zsh-history-substring-search.git" "zsh-history-substring-search.zsh"
}

# --- Étape 4 : Thèmes (flavors) Yazi ---
install_yazi_flavor() {
  local flavor="$1"
  local pkg_spec="yazi-rs/flavors:$flavor"
  local target_dir="$YAZI_FLAVORS_DIR/$flavor.yazi"

  if [[ -f "$target_dir/flavor.toml" ]]; then
    log_ok "Flavor Yazi déjà installé : $flavor"
    return 0
  fi

  if [[ -d "$target_dir" ]]; then
    log_error "Le dossier $target_dir existe déjà mais semble incomplet (flavor.toml absent)."
    log_info "Vérifie ou déplace ce dossier manuellement avant de relancer le script."
    exit 1
  fi

  if [[ "$DRY_RUN" -eq 0 ]] && ! command -v ya >/dev/null 2>&1; then
    log_error "Commande 'ya' introuvable après l'installation de Yazi ; impossible d'installer le flavor $flavor."
    exit 1
  fi

  log_info "Installation du flavor Yazi : $flavor"
  run ya pkg add "$pkg_spec"
}

install_yazi_flavors() {
  log_info "=== 4. Thèmes Yazi (Catppuccin Mocha & Latte) ==="
  install_yazi_flavor "catppuccin-mocha"
  install_yazi_flavor "catppuccin-latte"
}

# --- Étape 5 : Sauvegarde et déploiement des configurations ---
ensure_backup_dir() {
  if [[ "$BACKUP_CREATED" -eq 0 ]]; then
    if [[ -e "$BACKUP_DIR" ]]; then
      BACKUP_DIR="${BACKUP_DIR}-$$"
    fi
    run mkdir -p "$BACKUP_ROOT"
    run chmod 700 "$BACKUP_ROOT"
    run mkdir -p "$BACKUP_DIR/fichiers"
    run chmod 700 "$BACKUP_DIR"
    if [[ "$DRY_RUN" -eq 0 ]]; then
      printf 'etat\trelatif\tdestination\n' > "$BACKUP_DIR/manifest.tsv"
      chmod 600 "$BACKUP_DIR/manifest.tsv"
    else
      log_info "[SIMULATION] Création du manifeste : $BACKUP_DIR/manifest.tsv"
    fi
    BACKUP_CREATED=1
  fi
}

deploy_config_file() {
  local src="$1"
  local dest="$2"
  local rel_path="$3"

  if [[ -z "$src" || -z "$dest" || -z "$rel_path" ]]; then
    log_error "Chemin vide détecté lors du déploiement d'une configuration."
    exit 1
  fi

  if [[ -d "$dest" && ! -L "$dest" ]]; then
    log_error "La destination est un dossier alors qu'un fichier est attendu : $dest"
    exit 1
  fi

  if [[ -f "$dest" && ! -L "$dest" ]] && cmp -s "$src" "$dest"; then
    log_ok "Déjà à jour : $dest"
    return 0
  fi

  local dest_parent
  dest_parent="$(dirname "$dest")"
  if [[ ! -d "$dest_parent" ]]; then
    run mkdir -p "$dest_parent"
  fi

  ensure_backup_dir

  if [[ -e "$dest" || -L "$dest" ]]; then
    local backup_target="$BACKUP_DIR/fichiers/$rel_path"
    local backup_parent
    backup_parent="$(dirname "$backup_target")"

    log_info "Sauvegarde de $dest -> $backup_target"
    run mkdir -p "$backup_parent"
    run cp -pP "$dest" "$backup_target"
    if [[ "$DRY_RUN" -eq 0 ]]; then
      printf 'existant\t%s\t%s\n' "$rel_path" "$dest" >> "$BACKUP_DIR/manifest.tsv"
    fi
    if [[ -L "$dest" ]]; then
      log_info "Suppression du lien symbolique avant copie : $dest"
      run unlink "$dest"
    fi
  else
    if [[ "$DRY_RUN" -eq 0 ]]; then
      printf 'nouveau\t%s\t%s\n' "$rel_path" "$dest" >> "$BACKUP_DIR/manifest.tsv"
    fi
  fi

  log_info "Copie de $src -> $dest"
  run cp "$src" "$dest"
}

deploy_configs() {
  log_info "=== 5. Déploiement des fichiers de configuration ==="
  deploy_config_file "$CONFIG_DIR/zshrc" "$HOME/.zshrc" ".zshrc"
  deploy_config_file "$CONFIG_DIR/starship.toml" "$HOME/.config/starship.toml" ".config/starship.toml"
  deploy_config_file "$CONFIG_DIR/starship-latte.toml" "$HOME/.config/starship-latte.toml" ".config/starship-latte.toml"
  deploy_config_file "$CONFIG_DIR/ghostty-config" "$HOME/.config/ghostty/config" ".config/ghostty/config"
  deploy_config_file "$CONFIG_DIR/yazi/yazi.toml" "$HOME/.config/yazi/yazi.toml" ".config/yazi/yazi.toml"
  deploy_config_file "$CONFIG_DIR/yazi/keymap.toml" "$HOME/.config/yazi/keymap.toml" ".config/yazi/keymap.toml"
  deploy_config_file "$CONFIG_DIR/yazi/theme.toml" "$HOME/.config/yazi/theme.toml" ".config/yazi/theme.toml"
  deploy_config_file "$CONFIG_DIR/bat/config" "$HOME/.config/bat/config" ".config/bat/config"

  warn_ghostty_macos_alt
}

# --- Bilan final ---
print_summary() {
  echo ""
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_info "=== Fin de la simulation (aucune modification effectuée) ==="
    log_info "Pour appliquer réellement : bash scripts/setup-shell.sh --apply"
  else
    log_ok "=== Installation et configuration terminées ==="
    if [[ "$BACKUP_CREATED" -eq 1 ]]; then
      log_info "Sauvegarde horodatée créée dans : $BACKUP_DIR"
      log_info "Si ton ancien ~/.zshrc contenait des réglages personnels, copie-les dans ~/.zshrc.local."
    fi
    log_info "Ouvre une nouvelle fenêtre Ghostty (ou exécute 'exec zsh') pour charger la configuration."
  fi
}

# --- Point d'entrée ---
main() {
  parse_args "$@"

  if [[ "$MODE_STATUS" -eq 1 ]]; then
    show_status
    exit 0
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_info "Mode SIMULATION actif (--dry-run par défaut). Aucune modification ne sera effectuée."
  else
    log_info "Mode APPLICATION actif (--apply)."
  fi

  check_prerequisites
  install_brew_formulas
  install_oh_my_zsh
  install_zsh_plugins
  install_yazi_flavors
  deploy_configs
  print_summary
}

main "$@"
