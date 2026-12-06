# shellcheck shell=bash
# Sourced, not exported: arrays cannot be exported.
# shellcheck disable=SC2034
SLURP_ARGS=(-d -b "@bg_main@b0" -c "@accent_blue@" -s "@accent_blue@20" -w 2 -B "#00000000")

# The colours the scripts draw with in a terminal (common.sh), as rrggbb.
UI_ACCENT_BLUE="@accent_blue:bare@"
UI_ACCENT_PURPLE="@accent_purple:bare@"
UI_WARNING="@warning:bare@"
UI_CRITICAL="@critical:bare@"
UI_TEXT_DIM="@text_dim:bare@"
