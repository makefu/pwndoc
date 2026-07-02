{ lib
, buildNpmPackage
, autoPatchelfHook
, stdenv
}:

# PwnDoc frontend: Quasar (Vue 3) SPA built to a static bundle (dist/spa) that
# nginx serves and reverse-proxies /api + /socket.io to the backend.
buildNpmPackage {
  pname = "pwndoc-frontend";
  version = "1.0.0";

  src = ../frontend;

  npmDepsHash = "sha256-+CdWvQhlZSDOPjc2ruUpZn6PwK5cu89ArSokKfRXp20=";

  # sass-embedded ships a prebuilt dart ELF that must be patched to run on NixOS.
  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = [ stdenv.cc.cc.lib ];
  # musl variants of native deps are unused on a glibc host; don't fail on them.
  autoPatchelfIgnoreMissingDeps = [ "libc.musl-x86_64.so.1" ];

  # Quasar's webpack toolchain uses MD4 hashing, unsupported under OpenSSL 3
  # (Node 17+) without the legacy provider.
  NODE_OPTIONS = "--openssl-legacy-provider";

  # `npm run build` == `quasar build` -> dist/spa.
  buildPhase = ''
    runHook preBuild
    autoPatchelf node_modules
    npm run build
    runHook postBuild
  '';

  # Vitest unit tests (jsdom, no browser/backend/DB) run hermetically in-build.
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    npm run test:run
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    cp -r dist/spa $out
    runHook postInstall
  '';

  meta = {
    description = "PwnDoc pentest reporting frontend (Quasar SPA)";
    homepage = "https://github.com/pwndoc/pwndoc";
    license = lib.licenses.gpl3Only;
    platforms = lib.platforms.all;
  };
}
