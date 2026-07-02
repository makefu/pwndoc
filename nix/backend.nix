{ lib
, buildNpmPackage
, nodejs
, python3
, makeWrapper
}:

# PwnDoc backend: Express/Socket.io API server (HTTPS on port 4242).
#
# Runtime-writable state (JWT secret, uploaded templates, backups) is relocated
# via the PWNDOC_HOME env var (see backend/src/lib/paths.js); the NixOS module
# points it at the systemd StateDirectory. The store copy ships the default
# report template and config so first boot can seed that state.
buildNpmPackage {
  pname = "pwndoc-backend";
  version = "0.0.1";

  src = ../backend;

  npmDepsHash = "sha256-4E+yGL3b6s4g9m38cH0Bpt6i7eeTOj5JLjGcFZ09EEY=";

  # docxtemplater-image-module-pwndoc is a `github:` dependency; the npm deps
  # fetcher needs this to resolve git specifiers from the lockfile.
  forceGitDeps = true;

  # bcrypt is a native addon: node-gyp needs python3 + a C toolchain. No prebuilt
  # binaries are available offline, so it is compiled from source in the sandbox.
  nativeBuildInputs = [ python3 makeWrapper ];

  # The backend has no build step (it is `node src/app.js`).
  dontNpmBuild = true;

  # `npm prune` (installPhase) writes into the npm cache.
  makeCacheWritable = true;

  # Modern nodejs ships full ICU, so the `full-icu` install script is a no-op and
  # needs no network.
  installPhase = ''
    runHook preInstall

    npm prune --omit=dev

    mkdir -p $out/lib/pwndoc-backend
    cp -r . $out/lib/pwndoc-backend

    makeWrapper ${lib.getExe nodejs} $out/bin/pwndoc-backend \
      --add-flags $out/lib/pwndoc-backend/src/app.js \
      --set NODE_ENV prod

    runHook postInstall
  '';

  meta = {
    description = "PwnDoc pentest reporting backend (Express API)";
    homepage = "https://github.com/pwndoc/pwndoc";
    license = lib.licenses.gpl3Only;
    mainProgram = "pwndoc-backend";
    platforms = lib.platforms.linux;
  };
}
