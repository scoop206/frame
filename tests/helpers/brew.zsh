# A fake Homebrew prefix: frame installed the way a formula would. Nothing here
# runs brew.

brew_keg() {
  # brew_keg PREFIX VERSION — frame's runtime files in PREFIX/Cellar/frame/VERSION.
  local libexec="$1/Cellar/frame/$2/libexec" f
  mkdir -p "$libexec/assets" "$1/Cellar/frame/$2/bin"
  for f in bin commands lib layouts claude services templates buffers.json kv.defaults; do
    cp -R "$FRAME_CHECKOUT/$f" "$libexec/"
  done
  cp "$FRAME_CHECKOUT/assets/frame_badge.png" "$libexec/assets/"
  print -r -- "v$2" > "$libexec/VERSION"
  ln -s ../libexec/bin/frame "$1/Cellar/frame/$2/bin/frame"
}

brew_link() {
  # brew_link PREFIX VERSION — point opt/frame and bin/frame at VERSION.
  mkdir -p "$1/opt" "$1/bin"
  rm -f "$1/opt/frame" "$1/bin/frame"
  ln -s "../Cellar/frame/$2" "$1/opt/frame"
  ln -s "../Cellar/frame/$2/bin/frame" "$1/bin/frame"
}

brew_install() { brew_keg "$1" "$2"; brew_link "$1" "$2"; FRAME_BIN="$1/bin/frame"; }

brew_upgrade() {
  # brew_upgrade PREFIX OLD NEW — install NEW, repoint the links, delete OLD.
  brew_keg "$1" "$3"
  brew_link "$1" "$3"
  rm -rf "$1/Cellar/frame/$2"
}
