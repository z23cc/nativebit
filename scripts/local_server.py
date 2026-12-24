"""The HTTP server of the local tools."""

import http.server
import socketserver


class LocalServer(http.server.ThreadingHTTPServer):
    """Serves this machine alone, on a free port of 127.0.0.1."""

    def __init__(self, handler) -> None:
        super().__init__(("127.0.0.1", 0), handler)

    def server_bind(self) -> None:
        # HTTPServer also looks up the name of the address, and can wait half a minute for it.
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address
