{ config, lib, pkgs, ... }:

let
  cfg = config.services.pwndoc;

  # Effective TLS material for the public nginx endpoint. When the user does not
  # supply certs we generate a self-signed pair (see pwndoc-selfsigned below).
  selfSignedDir = "/var/lib/pwndoc-nginx";
  useSelfSigned = cfg.tls.cert == null || cfg.tls.key == null;
  tlsCert = if useSelfSigned then "${selfSignedDir}/server.crt" else cfg.tls.cert;
  tlsKey = if useSelfSigned then "${selfSignedDir}/server.key" else cfg.tls.key;

  stateDir = cfg.stateDir;

  # A local DB is provisioned only when no external URI is given.
  useLocalDb = cfg.database.uri == null;
  dbService =
    if !useLocalDb then null
    else if cfg.database.backend == "mongodb" then "mongodb.service"
    else "ferretdb.service";
in
{
  options.services.pwndoc = {
    enable = lib.mkEnableOption "PwnDoc pentest reporting application";

    backend.package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ./backend.nix { };
      defaultText = lib.literalExpression "pkgs.callPackage ./backend.nix { }";
      description = "The PwnDoc backend package to run.";
    };

    frontend.package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ./frontend.nix { };
      defaultText = lib.literalExpression "pkgs.callPackage ./frontend.nix { }";
      description = "The PwnDoc frontend (static SPA) package to serve.";
    };

    domain = lib.mkOption {
      type = lib.types.str;
      default = "localhost";
      description = "Server name / virtual host for the nginx front end.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8443;
      description = "HTTPS port the nginx front end listens on.";
    };

    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/pwndoc";
      description = "Writable state directory (PWNDOC_HOME) for the backend.";
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Open the nginx HTTPS port in the firewall.";
    };

    database.backend = lib.mkOption {
      type = lib.types.enum [ "ferretdb" "mongodb" ];
      default = "ferretdb";
      description = ''
        Which local MongoDB-compatible database to provision when database.uri
        is null.

        - "ferretdb": upstream services.ferretdb (FOSS, default). Runs PwnDoc
          fully. Note that FerretDB 1.24 does not implement a few index features
          (partialFilterExpression, collation), so those indexes are skipped;
          the app degrades gracefully (index sync is best-effort). Uniqueness
          for custom fields / roles is then enforced by application logic only.
        - "mongodb": upstream services.mongodb using the prebuilt mongodb-ce
          binary (unfree, SSPL; no from-source compile). Full index fidelity.
      '';
    };

    database.uri = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "mongodb://127.0.0.1:27017/pwndoc";
      description = ''
        MongoDB-compatible connection URI for the backend. When null, a local
        database (see database.backend) is provisioned and used.
      '';
    };

    languagetool = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Run a local LanguageTool service for spellchecking.";
      };
      url = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          LanguageTool base URL for the backend (LT_URL). Defaults to the local
          service when languagetool.enable is true.
        '';
      };
    };

    tls = {
      cert = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Path to the nginx TLS certificate. Self-signed if unset.";
      };
      key = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Path to the nginx TLS private key. Self-signed if unset.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    # ---- Database: provisioned locally unless an external URI is provided ----
    services.mongodb = lib.mkIf (useLocalDb && cfg.database.backend == "mongodb") {
      enable = true;
      # Prebuilt binary (no from-source compile). https://wiki.nixos.org/wiki/MongoDB
      package = lib.mkDefault pkgs.mongodb-ce;
    };
    services.ferretdb.enable = lib.mkIf (useLocalDb && cfg.database.backend == "ferretdb") true;

    # ---- LanguageTool -------------------------------------------------------
    services.languagetool.enable = lib.mkIf cfg.languagetool.enable true;

    # ---- Backend API service ------------------------------------------------
    systemd.services.pwndoc-backend = {
      description = "PwnDoc backend API";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ]
        ++ lib.optional (dbService != null) dbService
        ++ lib.optional cfg.languagetool.enable "languagetool.service";
      wants = lib.optional (dbService != null) dbService;

      environment = {
        NODE_ENV = "prod";
        PWNDOC_HOME = stateDir;
      } // (if cfg.database.uri != null then {
        MONGODB_URI = cfg.database.uri;
      } else {
        DB_SERVER = "127.0.0.1";
        DB_NAME = "pwndoc";
      }) // lib.optionalAttrs cfg.languagetool.enable {
        LT_URL =
          if cfg.languagetool.url != null
          then cfg.languagetool.url
          else "http://127.0.0.1:${toString config.services.languagetool.port}";
      };

      path = [ pkgs.openssl ];

      preStart = ''
        set -eu
        mkdir -p ${stateDir}/config ${stateDir}/ssl ${stateDir}/report-templates ${stateDir}/backup

        # Backend HTTPS (port 4242) is internal only; a self-signed cert suffices.
        if [ ! -f ${stateDir}/ssl/server.key ]; then
          openssl req -x509 -newkey rsa:2048 -nodes \
            -keyout ${stateDir}/ssl/server.key \
            -out ${stateDir}/ssl/server.cert \
            -days 3650 -subj "/CN=pwndoc-backend"
        fi

        # Seed the bundled default report template on first run.
        if [ -z "$(ls -A ${stateDir}/report-templates 2>/dev/null)" ]; then
          cp -a ${cfg.backend.package}/lib/pwndoc-backend/report-templates/. \
            ${stateDir}/report-templates/ || true
        fi
      '';

      serviceConfig = {
        Type = "simple";
        ExecStart = "${cfg.backend.package}/bin/pwndoc-backend";
        StateDirectory = "pwndoc";
        WorkingDirectory = stateDir;
        DynamicUser = true;
        Restart = "on-failure";
        RestartSec = 2;
      };
    };

    # ---- Self-signed cert for the public nginx endpoint ---------------------
    systemd.services.pwndoc-selfsigned = lib.mkIf useSelfSigned {
      description = "Generate self-signed TLS cert for PwnDoc nginx";
      wantedBy = [ "multi-user.target" ];
      before = [ "nginx.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      path = [ pkgs.openssl ];
      script = ''
        set -eu
        mkdir -p ${selfSignedDir}
        if [ ! -f ${tlsKey} ]; then
          openssl req -x509 -newkey rsa:2048 -nodes \
            -keyout ${tlsKey} -out ${tlsCert} \
            -days 3650 -subj "/CN=${cfg.domain}"
          # Self-signed localhost key: readable by the nginx pre-start check.
          chmod 644 ${tlsKey}
        fi
      '';
    };

    # ---- Frontend + reverse proxy via upstream nginx module -----------------
    services.nginx = {
      enable = true;
      recommendedProxySettings = true;
      recommendedTlsSettings = true;

      virtualHosts.${cfg.domain} = {
        default = true;
        onlySSL = true;
        listen = [{ addr = "0.0.0.0"; port = cfg.port; ssl = true; }];
        sslCertificate = tlsCert;
        sslCertificateKey = tlsKey;

        root = cfg.frontend.package;

        locations."/" = {
          tryFiles = "$uri $uri/ /index.html";
          extraConfig = "client_max_body_size 0;";
        };

        # Backend speaks HTTPS with a self-signed cert -> disable upstream verify.
        locations."/api/" = {
          proxyPass = "https://127.0.0.1:4242";
          proxyWebsockets = true;
          extraConfig = ''
            proxy_ssl_verify off;
            client_max_body_size 0;
            proxy_request_buffering off;
          '';
        };

        locations."/socket.io/" = {
          proxyPass = "https://127.0.0.1:4242";
          proxyWebsockets = true;
          extraConfig = "proxy_ssl_verify off;";
        };
      };
    };

    systemd.services.nginx = lib.mkIf useSelfSigned {
      after = [ "pwndoc-selfsigned.service" ];
      requires = [ "pwndoc-selfsigned.service" ];
    };

    networking.firewall.allowedTCPPorts = lib.mkIf cfg.openFirewall [ cfg.port ];
  };
}
