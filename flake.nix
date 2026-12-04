{
  description = "Destiny host development tools and an Incus NixOS support image";

  # Pin nixpkgs to a reviewed commit; update deliberately, not on every build.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade";

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
    in
    {
      # Tooling only: nix develop on CachyOS does not start a container or VM.
      devShells.${system}.default = pkgs.mkShell {
        packages = with pkgs; [
          autoconf
          automake
          clang
          cmake
          curl
          git
          gnumake
          helm
          incus
          jq
          kubectl
          libtool
          ninja
          openssl
          patchelf
          pkg-config
          powershell
          protobuf
          python3
          rustup
          unzip
          zip
        ];
        shellHook = ''
          echo "Destiny native development shell (CachyOS host; no containers started)"
        '';
      };

      # A separate NixOS supporting instance for the Incus CI environment.
      # This is NOT a Talos Kubernetes node.
      nixosConfigurations.ciSupport = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [
          "${nixpkgs}/nixos/modules/virtualisation/lxc-container.nix"
          ({ pkgs, ... }: {
            system.stateVersion = "26.11";
            networking.hostName = "destiny-ci-support";
            environment.systemPackages = with pkgs; [
              curl
              git
              jq
              kubectl
              helm
              powershell
            ];
          })
        ];
      };
    };
}
