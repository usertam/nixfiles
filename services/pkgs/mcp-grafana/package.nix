{ mcp-grafana }:

mcp-grafana.overrideAttrs (prev: {
  patches = (prev.patches or [ ]) ++ [
    # Dial a unix socket instead of the host and port of GRAFANA_URL, when
    # GRAFANA_UNIX_SOCKET is set.
    ./0001-dial-unix-socket.patch
    # Listen on a unix socket, when --address is given as unix:/path.
    ./0002-listen-unix-socket.patch
  ];
})
