# ==============================================================================
# Bibliothèque de compatibilité : scripts/sauvegarde.inc
# Délègue les fonctions de sauvegarde vérifiée à scripts/lib/sauvegarde.inc.
# ==============================================================================

_SAUVEGARDE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/sauvegarde.inc
source "$_SAUVEGARDE_DIR/lib/sauvegarde.inc"
