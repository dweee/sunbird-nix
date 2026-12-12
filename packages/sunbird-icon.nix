# Sunbird's mark as hicolor icons (icon name: sunbird). Each size is rendered
# directly rather than scaled, so the small ones stay sharp.
{ runCommand, python3 }:

runCommand "sunbird-icon" { nativeBuildInputs = [ python3 ]; } ''
  for size in 16 24 32 48 64 128 256 512; do
    dir=$out/share/icons/hicolor/''${size}x''${size}/apps
    mkdir -p "$dir"
    python3 -I ${./sunbird-icon.py} "$dir/sunbird.png" "$size"
  done
''
