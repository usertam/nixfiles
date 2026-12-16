{ buildGoModule, fetchFromGitHub, grafanaPlugins }:

let
  prebuilt = grafanaPlugins.victoriametrics-metrics-datasource;
  executable = "victoriametrics_metrics_backend_plugin";

  # The plugin is distributed prebuilt, so build its backend from source to
  # patch it. The frontend needs no changes and is kept as distributed.
  backend = buildGoModule {
    pname = "${prebuilt.pname}-backend";
    inherit (prebuilt) version;

    src = fetchFromGitHub {
      owner = "VictoriaMetrics";
      repo = "victoriametrics-datasource";
      tag = "v${prebuilt.version}";
      hash = "sha256-Auv1K2p0HsfLrIKONN2sfA6+uMxrWn/772tfjSI0AU8=";
    };
    vendorHash = null;

    patches = [
      # Dial a unix socket instead of the datasource URL, when
      # jsonData.unixSocket is set on the datasource.
      ./0001-unix-socket.patch
    ];

    # Build like grafana-plugin-sdk-go does for the upstream releases.
    subPackages = [ "pkg" "pkg/plugin" ];
    env.CGO_ENABLED = 0;
    tags = [ "arrow_json_stdlib" ];
    ldflags = [
      "-s"
      "-w"
      "-X 'github.com/grafana/grafana-plugin-sdk-go/build/buildinfo.buildInfoJSON=${
        builtins.toJSON { pluginID = prebuilt.pname; inherit (prebuilt) version; }
      }'"
    ];

    # The tests serve HTTP on loopback.
    __darwinAllowLocalNetworking = true;

    postInstall = ''
      mv $out/bin/pkg $out/bin/${executable}_''${GOOS}_''${GOARCH}
    '';
  };
in

prebuilt.overrideAttrs (prev: {
  # Swap the prebuilt backends for the patched one. That invalidates the
  # signature, and Grafana refuses a plugin not matching its manifest outright,
  # while one without a manifest can be allowed as an unsigned plugin.
  installPhase = prev.installPhase + ''
    rm $out/${executable}_* $out/MANIFEST.txt
    cp ${backend}/bin/${executable}_* $out
  '';

  passthru = prev.passthru // { inherit backend; };
})
