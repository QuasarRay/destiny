{
  description = "Destiny host and CI dependencies with Incus NixOS helper images";

  # The Nix store's content integrity remains enforced. Workflow source/binary
  # provenance is separately suspended by DESTINY_SUSPEND_HASH_PROVENANCE=true.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade";

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      toolPackages = with pkgs; [
        acl
        attr
        autoconf
        automake
        bash
        binutils
        bzip2
        cacert
        clang
        cmake
        coreutils
        curl
        dnsmasq
        file
        findutils
        git
        gnumake
        gnugrep
        gnused
        gzip
        kubernetes-helm
        incus
        iproute2
        jq
        kubectl
        libtool
        lxc
        ninja
        nftables
        openssl
        patchelf
        pkg-config
        powershell
        protobuf
        rustup
        rsync
        shadow
        socat
        squashfsTools
        gnutar
        unzip
        util-linux
        xz
        zip
      ];
    in
    {
      # A single Nix-managed profile can be installed from CachyOS or Ubuntu:
      # nix profile install --profile <path> .#ci-tools
      # Expose only the Nix DBus shared-library closure for the Incus service.
      # Do not publish this library path globally in CI: Ubuntu Python uses a
      # different glibc ABI.
      packages.${system} = {
        incusLibDbus = nixpkgs.lib.getLib pkgs.dbus;
        ci-tools = pkgs.buildEnv {
          name = "destiny-ci-tools";
          paths = toolPackages;
          pathsToLink = [ "/bin" ];
          ignoreCollisions = true;
        };
      };
      devShells.${system}.default = pkgs.mkShell {
        packages = toolPackages ++ [ pkgs.python312 ];
        shellHook = ''
          export DESTINY_SUSPEND_HASH_PROVENANCE=true
          echo "Destiny native development shell (provenance suspended; no containers started)"
        '';
      };

      # NixOS system container image for non-Kubernetes CI support workloads.
      nixosConfigurations.ciSupport = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [
          "${nixpkgs}/nixos/modules/virtualisation/lxc-container.nix"
          ({ pkgs, ... }: {
            system.stateVersion = "26.11";
            networking.hostName = "destiny-ci-support";
            environment.systemPackages = with pkgs; [
              curl git jq kubernetes-helm kubectl powershell python312
            ];
          })
        ];
      };

      # Ephemeral non-K8s shadow-test PostgreSQL, replacing postgres:17-bookworm.
      # The fixed credential is restricted to disposable, private CI instances:
      # this image must never be exposed publicly or used for production data.
      nixosConfigurations.ciPostgres = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [
          "${nixpkgs}/nixos/modules/virtualisation/lxc-container.nix"
          ({ pkgs, lib, ... }: {
            system.stateVersion = "26.11";
            networking.hostName = "destiny-ci-postgres";
            networking.firewall.allowedTCPPorts = [ 5432 ];
            environment.systemPackages = [ pkgs.postgresql_17 pkgs.curl ];
            services.postgresql = {
              enable = true;
              package = pkgs.postgresql_17;
              settings.listen_addresses = "*";
              authentication = lib.mkForce ''
                local all all peer
                host all shadow 0.0.0.0/0 scram-sha-256
              '';
              initialScript = pkgs.writeText "destiny-ci-shadow-init.sql" ''
                CREATE USER shadow WITH PASSWORD 'shadow';
                CREATE DATABASE shadow OWNER shadow;
              '';
            };
          })
        ];
      };
    };
}
