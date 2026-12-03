# Saves, built from the private `saves` flake input for home/prog/saves.nix.
# top builds it natively; book's is cross-built on top (lib/air-offload.nix),
# which passes the x86 Qt as hostQt and book's Rust target.
{ lib, stdenv, src, root, peer, cmake, cargo, rustc, cargoSetupHook, importCargoLock,
  wrapQtAppsHook, qt6, libglvnd, vulkan-headers, ffmpeg, yt-dlp, gallery-dl, curl,
  coreutils, openssh, python3, hostQt ? null, rustTarget ? null, classic ? false }:
let
  cross = hostQt != null;
  cookiePython = python3.withPackages (_: gallery-dl.propagatedBuildInputs);
in
stdenv.mkDerivation {
  pname = if classic then "saves-classic" else "saves";
  version = "0-${src.shortRev or "dirty"}";
  inherit src;
  patches = [ ./saves-instagram.patch ./saves-bookmark-order.patch ] ++ lib.optionals classic [
    ./saves-classic-popup.patch ./saves-classic-previews.patch ./saves-classic-progress.patch
    ./saves-classic-pause-instagram.patch
  ] ++ lib.optional (classic && cross) ./saves-classic-air-scroll.patch;
  cargoDeps = importCargoLock { lockFile = "${src}/Cargo.lock"; };
  nativeBuildInputs = [ cmake cargo rustc cargoSetupHook wrapQtAppsHook ];
  buildInputs = [ qt6.qtbase qt6.qtmultimedia qt6.qtsvg libglvnd vulkan-headers ];
  # CMake runs a plain `cargo build`; cross, cargo targets book and writes
  # the library under the target's triple.
  postPatch = lib.optionalString classic ''
    substituteInPlace native/main.cpp \
      --replace-fail 'setApplicationName("Saves")' 'setApplicationName("Saves Classic")' \
      --replace-fail 'setWindowTitle("Saves")' 'setWindowTitle("Saves Classic")'
    substituteInPlace native/mpris.h \
      --replace-fail 'return "Saves";' 'return "Saves Classic";' \
      --replace-fail 'return "saves";' 'return "saves-classic";'
  '' + lib.optionalString cross ''
    substituteInPlace CMakeLists.txt --replace-fail cargo/release/ cargo/${rustTarget}/release/
  '';
  postInstall = lib.optionalString classic ''
    mv "$out/bin/saves" "$out/bin/saves-classic"
    mv "$out/share/applications/saves.desktop" "$out/share/applications/saves-classic.desktop"
    substituteInPlace "$out/share/applications/saves-classic.desktop" \
      --replace-fail 'Name=Saves' 'Name=Saves Classic' \
      --replace-fail '/bin/saves' '/bin/saves-classic'
  '';
  postConfigure = lib.optionalString (classic && !cross) ''
    cp ${./saves-classic-popup-test.cpp} ../native/popup-test.cpp
    cat >> ../CMakeLists.txt <<'EOF'
add_executable(saves-popup-test native/popup-test.cpp native/mpris.h)
set_target_properties(saves-popup-test PROPERTIES AUTOMOC ON)
add_dependencies(saves-popup-test saves-rust)
target_compile_definitions(saves-popup-test PRIVATE SAVES_ROOT="/nonexistent-saves-test-root")
get_target_property(SAVES_TEST_LIBS saves LINK_LIBRARIES)
target_link_libraries(saves-popup-test PRIVATE ''${SAVES_TEST_LIBS})
EOF
    cmake ..
  '';
  nativeCheckInputs = [ ffmpeg ];
  doCheck = !cross;
  checkPhase = lib.optionalString (!cross) ''
    runHook preCheck
    export QT_QPA_PLATFORM=offscreen
    export QT_PLUGIN_PATH=${qt6.qtmultimedia}/${qt6.qtbase.qtPluginPrefix}
    export PULSE_SERVER=unix:/nonexistent-saves-test-pulse PIPEWIRE_REMOTE=nonexistent-saves-test-pipewire
    unset DISPLAY WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE
    source ${../tools/lib/session-guard.sh}
    sg_require_offscreen
    testRoot=$(mktemp -d)
    trap 'rm -rf "$testRoot"' EXIT
    export XDG_CONFIG_HOME="$testRoot/config" XDG_CACHE_HOME="$testRoot/cache"
    export XDG_DATA_HOME="$testRoot/share" XDG_RUNTIME_DIR="$testRoot/runtime"
    mkdir -p "$XDG_RUNTIME_DIR" "$testRoot/data"
    chmod 700 "$XDG_RUNTIME_DIR"
    export SAVES_TEST_ROOT="$testRoot"
    export SAVES_CLIPFILE_PYTHON=${python3}/bin/python3
    export SAVES_CLIPFILE="$testRoot/clipboard-stub.py"
    cat > "$SAVES_CLIPFILE" <<'EOF'
import json, os, sys
with open(os.environ["SAVES_TEST_ROOT"] + "/copied.json", "w") as f:
    json.dump(sys.argv[1:], f)
EOF
    cp ${./saves-instagram.py} "$testRoot/saves-instagram.py"
    cp ${./saves-instagram-test.py} "$testRoot/saves-instagram-test.py"
    ${python3}/bin/python3 -B "$testRoot/saves-instagram-test.py"
    cargo test --offline --lib
    ${lib.optionalString classic ''
      ffmpeg -nostdin -loglevel error -f lavfi -i testsrc2=size=80x60:rate=10 \
        -t 1 -an -c:v mpeg4 "$testRoot/data/preview.mp4"
    ''}
    ${lib.optionalString classic "DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent-saves-test-bus ./saves-popup-test"}
    runHook postCheck
  '';
  env = lib.optionalAttrs cross { CARGO_BUILD_TARGET = rustTarget; };
  # rusqlite bundles SQLite into the static library. cargoSetupHook's
  # system-library default would link it dynamically instead, and the C++
  # link line never names libsqlite3.
  preBuild = "unset LIBSQLITE3_SYS_USE_PKG_CONFIG";
  cmakeFlags = [
    "-DSAVES_ROOT=${root}"
    "-DSAVES_DESKTOP_EXEC=${placeholder "out"}/bin/saves"
  ] ++ lib.optionals cross [
    "-DQT_HOST_PATH=${hostQt}"
    "-DQT_HOST_PATH_CMAKE_DIR=${hostQt}/lib/cmake"
    "-DQt6CoreTools_DIR=${hostQt}/lib/cmake/Qt6CoreTools"
    "-DQt6GuiTools_DIR=${hostQt}/lib/cmake/Qt6GuiTools"
    "-DQt6WidgetsTools_DIR=${hostQt}/lib/cmake/Qt6WidgetsTools"
    "-DQt6DBusTools_DIR=${hostQt}/lib/cmake/Qt6DBusTools"
  ];
  # Suffixed, not prefixed: the profile's pinned yt-dlp and gallery-dl
  # (home/pkgs/media/aquire.nix) carry the site fixes and must win.
  # SAVES_PEER: the other host, which a fetch asks first so the two never
  # download the same posts into the synced library at once.
  qtWrapperArgs = [
    "--suffix PATH : ${lib.makeBinPath [ ffmpeg yt-dlp gallery-dl curl coreutils openssh ]}"
    "--set-default SAVES_PEER ${peer}"
    "--set SAVES_COOKIE_PYTHON ${cookiePython}/bin/python3"
    "--set SAVES_GALLERY_MODULE ${gallery-dl}/${python3.sitePackages}"
    "--set SAVES_INSTAGRAM_FETCH ${./saves-instagram.py}"
  ] ++ lib.optionals classic [
    "--set SAVES_CLIPFILE_PYTHON ${python3}/bin/python3"
    "--set SAVES_CLIPFILE ${../apps/pylib/clipfile.py}"
  ];
}
