{ prometheus-unbound-exporter }:

prometheus-unbound-exporter.overrideAttrs (prev: {
  patches = (prev.patches or [ ]) ++ [
    # Serve on a systemd socket, when --web.systemd-socket is given.
    ./0001-web-systemd-socket.patch
  ];
})
