"""Petit proxy d'essai à identifiant obligatoire, pour real-linux.sh et real-bsd.sh.

Réservé aux essais automatiques : « proxy_essai.py PORT IDENTIFIANT:MOTDEPASSE [HÔTE...] ».
Il n'accepte que les hôtes donnés (« .exemple.org » : tout le domaine ; par défaut
l'hébergement des scripts), en HTTPS (méthode CONNECT) ou en HTTP (GET http://...), et
n'écrit jamais l'identifiant dans son journal.
"""
import base64
import select
import socket
import socketserver
import sys
from urllib.parse import urlsplit

AUTORISES = tuple(h.lower() for h in sys.argv[3:] or ["raw.githubusercontent.com"])
ATTENDU = "Basic " + base64.b64encode(sys.argv[2].encode()).decode()


def autorise(hote, port):
    """Hôte de la liste, sur les seuls ports 80 et 443."""
    hote = (hote or "").lower()
    return port in (80, 443) and any(hote == a or (a[0] == "." and hote.endswith(a)) for a in AUTORISES)


class Proxy(socketserver.StreamRequestHandler):
    timeout = 60

    def handle(self):
        demande = self.rfile.readline(4096).decode("latin-1").split()
        lignes = []
        while True:
            ligne = self.rfile.readline(8192).decode("latin-1").strip()
            if not ligne:
                break
            lignes.append(ligne)
        entetes = {n.lower(): v.strip() for n, _, v in (ligne.partition(":") for ligne in lignes)}
        if len(demande) < 2:
            return None
        methode, cible = demande[:2]
        url = urlsplit("//" + cible if methode == "CONNECT" else cible)
        port = url.port or 80
        if methode not in ("CONNECT", "GET", "HEAD") or url.scheme not in ("", "http") or not autorise(url.hostname, port):
            return self.repondre("403 Forbidden", demande[:2])
        if entetes.get("proxy-authorization") != ATTENDU:
            return self.repondre("407 Proxy Authentication Required", demande[:2],
                                 'Proxy-Authenticate: Basic realm="essai"\r\n')
        with socket.create_connection((url.hostname, port), timeout=20) as distant:
            if methode == "CONNECT":
                self.wfile.write(b"HTTP/1.1 200 Connection established\r\n\r\n")
                print("200", methode, cible, flush=True)
                return self.relayer(distant)
            chemin = (url.path or "/") + ("?" + url.query if url.query else "")
            gardes = [ligne for ligne in lignes if not ligne.lower().startswith(("proxy-", "connection:"))]
            distant.sendall("\r\n".join([f"{methode} {chemin} HTTP/1.1", *gardes, "Connection: close", "", ""]).encode("latin-1"))
            debut = distant.recv(65536)
            print((debut.split(b" ", 2) + [b"?", b"?"])[1].decode("latin-1"), methode, cible, flush=True)
            while debut:
                self.connection.sendall(debut)
                debut = distant.recv(65536)
        return None

    def relayer(self, distant):
        """Tunnel : recopie dans les deux sens jusqu'à la fin d'un des deux."""
        liens = [self.connection, distant]
        while True:
            prets, _, _ = select.select(liens, [], [], 60)
            if not prets:
                return
            for s in prets:
                donnees = s.recv(65536)
                if not donnees:
                    return
                (distant if s is self.connection else self.connection).sendall(donnees)

    def repondre(self, etat, demande, entete=""):
        print(etat, *demande, flush=True)
        self.wfile.write(f"HTTP/1.1 {etat}\r\n{entete}Content-Length: 0\r\nConnection: close\r\n\r\n".encode())


class Serveur(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == "__main__":
    Serveur(("0.0.0.0", int(sys.argv[1])), Proxy).serve_forever()
