{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  alsa-lib,
  at-spi2-atk,
  at-spi2-core,
  atk,
  cairo,
  cups,
  dbus,
  expat,
  fontconfig,
  freetype,
  gdk-pixbuf,
  glib,
  gtk3,
  gtk4,
  libX11,
  libxscrnsaver,
  libXcomposite,
  libXcursor,
  libXdamage,
  libXext,
  libXfixes,
  libXi,
  libXrandr,
  libXrender,
  libXtst,
  libdrm,
  libuuid,
  libxkbcommon,
  libxshmfence,
  libgbm,
  nspr,
  nss,
  pango,
  pipewire,
  udev,
  wayland,
  xdg-utils,
  wrapGAppsHook3,
  makeShellWrapper,
  libGL,
  libva,
  libpulseaudio,
  coreutils,
  libxcb,
  auroraVideo ? false,
}:

let
  pins = builtins.fromJSON (builtins.readFile ./pins.json);

  inherit (pins) version;

  arch =
    if stdenv.hostPlatform.system == "aarch64-linux" then
      "arm64"
    else if stdenv.hostPlatform.system == "x86_64-linux" then
      "amd64"
    else
      throw "Unsupported platform: ${stdenv.hostPlatform.system}";

  hash = pins.${arch};

  widevineSrc =
    if stdenv.hostPlatform.system == "aarch64-linux" then
      fetchurl {
        url = "https://dl.google.com/linux/chrome/deb/pool/main/g/google-chrome-stable/google-chrome-stable_${pins.widevine.version}_arm64.deb";
        hash = pins.widevine.arm64;
      }
    else
      null;

  deps = [
    alsa-lib
    at-spi2-atk
    at-spi2-core
    atk
    cairo
    cups
    dbus
    expat
    fontconfig
    freetype
    gdk-pixbuf
    glib
    gtk3
    gtk4
    libdrm
    libX11
    libGL
    libxkbcommon
    libxscrnsaver
    libXcomposite
    libXcursor
    libXdamage
    libXext
    libXfixes
    libXi
    libXrandr
    libXrender
    libxshmfence
    libXtst
    libuuid
    libgbm
    nspr
    nss
    pango
    pipewire
    udev
    wayland
    libpulseaudio
    libxcb
  ]
  ++ lib.optional auroraVideo libva;

  rpath = lib.makeLibraryPath deps + ":" + lib.makeSearchPathOutput "lib" "lib64" deps;
  binpath = lib.makeBinPath deps;

in
stdenv.mkDerivation {
  pname = "brave-origin";
  inherit version;

  src = fetchurl {
    url = "https://brave-browser-apt-release.s3.brave.com/pool/main/b/brave-origin/brave-origin_${version}_${arch}.deb";
    inherit hash;
  };

  dontConfigure = true;
  dontBuild = true;
  dontPatchELF = true;

  nativeBuildInputs = [
    dpkg
    wrapGAppsHook3
    makeShellWrapper
  ];

  buildInputs = [
    glib
    gtk3
    gtk4
  ];

  installPhase = ''
    runHook preInstall

    mkdir -p $out $out/bin

    cp -R usr/share $out
    cp -R opt/ $out/opt

    export BINARYWRAPPER=$out/opt/brave.com/brave-origin/brave-origin

    substituteInPlace $BINARYWRAPPER \
        --replace "/bin/bash" "${stdenv.shell}" \
        --replace "CHROME_WRAPPER" "WRAPPER"

    ln -sf $BINARYWRAPPER $out/bin/brave-origin

    for exe in $out/opt/brave.com/brave-origin/{brave,chrome_crashpad_handler}; do
        patchelf \
            --set-interpreter "$(cat $NIX_CC/nix-support/dynamic-linker)" \
            --set-rpath "${rpath}" $exe
    done

    substituteInPlace $out/share/applications/{brave-origin,com.brave.Origin}.desktop \
        --replace "/usr/bin/brave-origin-stable" "$out/bin/brave-origin" \
        --replace "/usr/bin/brave-origin" "$out/bin/brave-origin"

    # The deb's postinst registers these icons, and Nix never runs postinst.
    for s in 16 24 32 48 64 128 256; do
      install -Dm444 $out/opt/brave.com/brave-origin/product_logo_$s.png \
        $out/share/icons/hicolor/''${s}x''${s}/apps/brave-origin.png
    done

    ln -sf ${xdg-utils}/bin/xdg-settings $out/opt/brave.com/brave-origin/xdg-settings
    ln -sf ${xdg-utils}/bin/xdg-mime $out/opt/brave.com/brave-origin/xdg-mime
  ''
  + lib.optionalString (widevineSrc != null) ''
    dpkg-deb --fsys-tarfile ${widevineSrc} \
      | tar -xf - -C $out/opt/brave.com/brave-origin --strip-components=4 ./opt/google/chrome/WidevineCdm
  ''
  + ''

    runHook postInstall
  '';

  preFixup = ''
    gappsWrapperArgs+=(
      --prefix LD_LIBRARY_PATH : ${rpath}
      --prefix PATH : ${binpath}
      --suffix PATH : ${
        lib.makeBinPath [
          xdg-utils
          coreutils
        ]
      }
      --set CHROME_WRAPPER brave-origin
      --add-flags "--ozone-platform-hint=auto --enable-wayland-ime --wayland-text-input-version=3"
  ''
  + lib.optionalString auroraVideo ''
    # Under OpenGL the video chip's colors come out wrong, and Brave's own Vulkan loader never looks in /run.
    --set-default VK_DRIVER_FILES /run/opengl-driver/share/vulkan/icd.d/aurora_icd.aarch64.json
    # Vulkan turns WebGPU on, whose feature list identifies this GPU even under Strict fingerprinting.
    # Appended, since Brave keeps only the last feature list and the launchers pass their own.
    --append-flags "--use-angle=vulkan --enable-features=BraveShowStrictFingerprintingMode,Vulkan,VaapiVideoDecoder,VaapiIgnoreDriverChecks,DefaultANGLEVulkan,VulkanFromANGLE,AcceleratedVideoEncoder,VaapiVideoEncoder --disable-features=WebGPUService"
  ''
  + ''
    )
  '';

  meta = with lib; {
    homepage = "https://brave.com/";
    description = "Brave Origin: Minimalist, adblock-focused version of Brave Browser";
    license = licenses.unfree;
    platforms = [
      "aarch64-linux"
      "x86_64-linux"
    ];
    mainProgram = "brave-origin";
  };
}
