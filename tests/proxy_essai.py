"""Petit proxy d'essai (méthode CONNECT, identifiant obligatoire) pour real-linux.sh et real-bsd.sh.

Réservé aux essais automatiques : « proxy_essai.py PORT IDENTIFIANT:MOTDEPASSE [HÔTE...] ».
Il n'accepte que les hôtes donnés (par défaut l'hébergement des scripts), en HTTPS, et n'écrit
jamais l'identifiant dans son journal.
"""
import base64
import select
import socket
import socketserver
import sys

AUTORISES = {f"{h.lower()}:443" for h in sys.argv[3:] or ["raw.githubusercontent.com"]}
ATTENDU = "Basic " + base64.b64encode(sys.argv[2].encode()).decode()


class Proxy(socketserver.StreamRequestHandler):
    timeout = 60

    def handle(self):
        demande = self.rfile.readline(4096).decode("latin-1").split()
        entetes = {}
        while True:
            ligne = self.rfile.readline(8192).decode("latin-1").strip()
            if not ligne:
                break
            nom, _, valeur = ligne.partition(":")
            entetes[nom.lower()] = valeur.strip()
        if len(demande) < 2 or demande[0] != "CONNECT" or demande[1].lower() not in AUTORISES:
            return self.repondre("403 Forbidden", demande[:2])
        if entetes.get("proxy-authorization") != ATTENDU:
            return self.repondre("407 Proxy Authentication Required", demande[:2],
                                 'Proxy-Authenticate: Basic realm="essai"\r\n')
        hote, port = demande[1].split(":")
        with socket.create_connection((hote, int(port)), timeout=20) as distant:
            self.repondre("200 Connection established", demande[:2])
            liens = [self.connection, distant]
            while True:
                prets, _, _ = select.select(liens, [], [], 60)
                if not prets:
                    return None
                for s in prets:
                    donnees = s.recv(65536)
                    if not donnees:
                        return None
                    (distant if s is self.connection else self.connection).sendall(donnees)

    def repondre(self, etat, demande, entete=""):
        print(etat, *demande, flush=True)
        self.wfile.write(f"HTTP/1.1 {etat}\r\n{entete}\r\n".encode())


class Serveur(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == "__main__":
    Serveur(("0.0.0.0", int(sys.argv[1])), Proxy).serve_forever()
