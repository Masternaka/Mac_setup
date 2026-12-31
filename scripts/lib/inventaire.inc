# ==============================================================================
# Bibliothèque : scripts/lib/inventaire.inc
# Objectif     : Source unique des inventaires du projet :
#                  - Lecture sécurisée des Brewfiles (sans exécuter Ruby)
#                  - Inventaire des dépôts Git (Oh My Zsh + plugins Zsh)
#                  - Inventaire des flavors Yazi
#                  - Inventaire des fichiers de configuration livrables
#                  - Définitions des profils
# Compatibilité: macOS Bash 3.2+, set -euo pipefail.
# ==============================================================================

# --- Dépôts Git gérés ---
# Format de chaque entrée : nom|url_officielle|destination_rel_home|branche_attendue|fichier_sentinelle
# (destination_rel_home est évalué avec ZSH_CUSTOM_DIR pour les plugins)
GIT_REPOS_INVENTAIRE=(
  "oh-my-zsh|https://github.com/ohmyzsh/ohmyzsh.git|OH_MY_ZSH|master|oh-my-zsh.sh"
  "fzf-tab|https://github.com/Aloxaf/fzf-tab.git|PLUGIN|master|fzf-tab.plugin.zsh"
  "zsh-completions|https://github.com/zsh-users/zsh-completions.git|PLUGIN|master|zsh-completions.plugin.zsh"
  "zsh-autosuggestions|https://github.com/zsh-users/zsh-autosuggestions.git|PLUGIN|master|zsh-autosuggestions.zsh"
  "zsh-syntax-highlighting|https://github.com/zsh-users/zsh-syntax-highlighting.git|PLUGIN|master|zsh-syntax-highlighting.zsh"
  "zsh-history-substring-search|https://github.com/zsh-users/zsh-history-substring-search.git|PLUGIN|master|zsh-history-substring-search.zsh"
)

# --- Flavors Yazi gérés ---
YAZI_FLAVORS_INVENTAIRE=(
  "catppuccin-mocha"
  "catppuccin-latte"
)

# --- Fichiers de configuration livrables ---
# Format : source_rel_config|dest_rel_home|composant
CONFIG_FILES_INVENTAIRE=(
  "zshrc|.zshrc|zsh"
  "starship.toml|.config/starship.toml|starship"
  "starship-latte.toml|.config/starship-latte.toml|starship"
  "ghostty-config|.config/ghostty/config|ghostty"
  "yazi/yazi.toml|.config/yazi/yazi.toml|yazi"
  "yazi/keymap.toml|.config/yazi/keymap.toml|yazi"
  "yazi/theme.toml|.config/yazi/theme.toml|yazi"
  "bat/config|.config/bat/config|bat"
)

# --- Correspondance explicite cask -> bundle(s) .app (détection hors Homebrew) ---
# Format : nom_cask|NomBundle.app[|Variante.app...]
# Seuls les casks installant une application .app dans /Applications ou ~/Applications
# sont listés ici (les polices et outils CLI purs en sont exclus).
CASK_APPS_INVENTAIRE=(
  "ghostty|Ghostty.app"
  "caskhub|CaskHub.app|Caskhub.app"
  "droppy|Droppy.app"
  "fluidvoice|FluidVoice.app"
  "helium-browser|Helium.app|Helium Browser.app"
  "homebrew-app|Homebrew.app"
  "peel|Peel.app"
  "puremac|PureMac.app"
  "thaw|Thaw.app"
  "vorssaint|Vorssaint.app|VorsSaint.app"
)

# Les tests remplacent ces deux racines par des dossiers isolés.
detecter_app_hors_brew() {
  local entree racine bundle candidat
  local -a noms
  for entree in "${CASK_APPS_INVENTAIRE[@]}"; do
    [[ "${entree%%|*}" == "$1" ]] || continue
    IFS='|' read -r -a noms <<< "${entree#*|}"
    for racine in "${MAC_SETUP_APPLICATIONS_DIR:-/Applications}" "${MAC_SETUP_USER_APPLICATIONS_DIR:-$HOME/Applications}"; do
      for bundle in "${noms[@]}"; do
        candidat="${racine%/}/$bundle"
        if [[ -d "$candidat" || -L "$candidat" ]]; then
          printf '%s' "$candidat"
          return 0
        fi
      done
    done
  done
  return 1
}

# Résout le chemin complet d'un dépôt Git de l'inventaire.
resoudre_chemin_repo() {
  local nom="$1"
  local type_dest="$2"
  if [[ "$type_dest" == "OH_MY_ZSH" ]]; then
    printf '%s' "$OH_MY_ZSH_DIR"
  else
    printf '%s' "$ZSH_CUSTOM_DIR/plugins/$nom"
  fi
}

# Vérifie si un chemin relatif fait partie des fichiers de configuration gérés.
est_config_geree() {
  local cible="$1"
  local entree rel
  for entree in "${CONFIG_FILES_INVENTAIRE[@]}"; do
    IFS='|' read -r _ rel _ <<< "$entree"
    if [[ "$rel" == "$cible" ]]; then
      return 0
    fi
  done
  return 1
}

# Charge les entrées brew et cask d'un Brewfile sans jamais exécuter Ruby.
# Remplit BREW_FORMULAS et BREW_CASKS.
lire_brewfile() {
  local fichier="$1"
  local ligne nom
  local syntaxe='^(brew|cask) "([a-z0-9@+._-]+)"$'

  BREW_FORMULAS=()
  BREW_CASKS=()

  if [[ ! -f "$fichier" || -L "$fichier" ]]; then
    log_error "Fichier Brewfile introuvable ou invalide : $fichier"
    return 1
  fi

  while IFS= read -r ligne || [[ -n "$ligne" ]]; do
    case "$ligne" in
      ''|'#'*) continue ;;
    esac
    if [[ ! "$ligne" =~ $syntaxe ]]; then
      log_error "Déclaration non reconnue dans $fichier : $ligne"
      return 1
    fi
    nom="${BASH_REMATCH[2]}"
    if [[ "${BASH_REMATCH[1]}" == "brew" ]]; then
      BREW_FORMULAS+=("$nom")
    else
      BREW_CASKS+=("$nom")
    fi
  done < "$fichier"

  return 0
}

# Charge la révision approuvée facultative pour un dépôt Git depuis config/plugins-lock.tsv.
# Format attendu : nom<TAB>commit_40_hex
# Ne renvoie rien si non verrouillé ; renvoie une erreur si format corrompu.
lire_revision_verrouillee() {
  local nom_cible="$1"
  local lock_file="${CONFIG_DIR}/plugins-lock.tsv"
  if [[ ! -f "$lock_file" ]]; then
    return 0
  fi
  if [[ -L "$lock_file" ]]; then
    log_error "Fichier de verrouillage de plugins lié refusé : $lock_file"
    return 1
  fi
  local ligne nom rev
  while IFS= read -r ligne || [[ -n "$ligne" ]]; do
    case "$ligne" in
      ''|'#'*) continue ;;
    esac
    IFS=$'\t' read -r nom rev <<< "$ligne"
    if [[ "$nom" == "$nom_cible" ]]; then
      if [[ -z "$rev" ]]; then
        return 0
      fi
      if [[ ! "$rev" =~ ^[0-9a-f]{40}$ ]]; then
        log_error "Révision verrouillée invalide pour $nom_cible dans $lock_file : $rev"
        return 1
      fi
      printf '%s' "$rev"
      return 0
    fi
  done < "$lock_file"
  return 0
}

# Vérifie si une liste délimitée par sauts de ligne contient un élément exact.
contient_element() {
  [[ $'\n'"$1"$'\n' == *$'\n'"$2"$'\n'* ]]
}
