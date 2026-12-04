from pathlib import Path

app = Path(defines["app"])
files = [str(app)]
symlinks = {"Applications": "/Applications"}
icon = str(app / "Contents/Resources/AppIcon.icns")
background = defines["background"]
format = "UDZO"
compression_level = 9

# Window bounds include the title bar and, on some Macs, the Finder path bar.
window_rect = ((160, 120), (680, 460))
icon_locations = {app.name: (185, 110), "Applications": (495, 110)}
icon_size = 96
text_size = 13
