"""Application d'exemple : petit serveur web, à remplacer par la vôtre.

Bibliothèque standard seulement. Répond sur / et sur /sante (contrôle de santé),
écrit ses journaux sur la sortie standard et s'arrête proprement sur SIGTERM.
"""
import os
import signal
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Page(BaseHTTPRequestHandler):
    server_version = "exemple"
    sys_version = ""                     # n'annonce pas la version de Python

    def do_GET(self):
        code, texte = {"/": (200, "Bonjour\n"), "/sante": (200, "ok\n")}.get(
            self.path, (404, "introuvable\n"))
        corps = texte.encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(corps)))
        self.end_headers()
        self.wfile.write(corps)


if __name__ == "__main__":
    serveur = ThreadingHTTPServer(("", int(os.environ.get("PORT", "8080"))), Page)
    signal.signal(signal.SIGTERM, lambda *_: threading.Thread(target=serveur.shutdown).start())
    print("Serveur prêt", flush=True)
    serveur.serve_forever()
    print("Arrêt propre", flush=True)
