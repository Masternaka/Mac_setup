# ==============================================================================
# Bibliothèque de compatibilité : scripts/formules.inc
# Délègue la lecture sécurisée des Brewfiles à scripts/lib/inventaire.inc.
# ==============================================================================

_FORMULES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/inventaire.inc
source "$_FORMULES_DIR/lib/inventaire.inc"

charger_formules() {
  local fichier="$1"
  lire_brewfile "$fichier" || exit 1
  if [[ "${#BREW_FORMULAS[@]}" -eq 0 ]]; then
    log_error "Aucune formule dans $fichier."
    exit 1
  fi
  if ! INSTALLED_FORMULAS="$(brew list --formula -1)"; then
    log_error "Impossible de lire les formules installées."
    exit 1
  fi
}

contient_formule() {
  contient_element "$1" "$2"
}
