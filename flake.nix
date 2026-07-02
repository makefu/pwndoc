{
  description = "PwnDoc — pentest reporting app: Nix packages, NixOS module and tests";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      # allowUnfree: the default database backend is MongoDB (SSPL).
      pkgs = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };
    in
    {
      # Two separate package outputs: the API backend and the static SPA.
      packages.${system} = {
        pwndoc-backend = pkgs.callPackage ./nix/backend.nix { };
        pwndoc-frontend = pkgs.callPackage ./nix/frontend.nix { };
        default = self.packages.${system}.pwndoc-frontend;
      };

      overlays.default = final: _prev: {
        pwndoc-backend = final.callPackage ./nix/backend.nix { };
        pwndoc-frontend = final.callPackage ./nix/frontend.nix { };
      };

      nixosModules.pwndoc = import ./nix/module.nix;
      nixosModules.default = self.nixosModules.pwndoc;

      checks.${system} = {
        # Frontend unit tests (Vitest/jsdom) run inside the package build.
        frontend-unit = self.packages.${system}.pwndoc-frontend;

        # Backend Jest API suite: external check (needs FerretDB + LanguageTool).
        backend-api = import ./nix/tests/backend-api.nix {
          inherit pkgs;
          module = self.nixosModules.pwndoc;
        };

        # End-to-end: boot the full stack, create an account and a document.
        e2e = import ./nix/tests/e2e.nix {
          inherit pkgs;
          module = self.nixosModules.pwndoc;
        };
      };

      devShells.${system}.default = pkgs.mkShell {
        packages = [ pkgs.nodejs pkgs.python3 ];
      };
    };
}
