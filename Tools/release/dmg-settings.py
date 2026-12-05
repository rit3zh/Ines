# dmgbuild settings for the Inès installer window.
# release.sh passes: -D app=<path to Inès.app> -D background=<path to background.tiff>
import os.path

app = defines["app"]  # noqa: F821 (dmgbuild injects `defines`)
app_name = os.path.basename(app)

format = "ULFO"  # LZFSE: small, opens fast; macOS 10.11+
filesystem = "APFS"
size = None

files = [app]
symlinks = {"Applications": "/Applications"}
hide_extensions = [app_name]

background = defines["background"]  # noqa: F821
window_rect = ((200, 160), (600, 400))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False

icon_size = 112
text_size = 13
icon_locations = {
    app_name: (160, 190),
    "Applications": (440, 190),
}
