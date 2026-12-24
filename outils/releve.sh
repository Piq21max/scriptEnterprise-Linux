#!/bin/bash
# relevé ponctuel
fp() { h=$(mktemp -d); chmod 700 $h; gpg --batch -q --homedir $h --import "$1" >/dev/null 2>&1; gpg --batch --homedir $h --with-colons --fingerprint 2>/dev/null | awk -F: '$1=="pub"{p=1;e=$7} $1=="fpr"&&p{f=$10;p=0;u=1} $1=="uid"&&u{print "    " f " expire=" (e?strftime("%F",e):"-") " " $10;u=0}'; }
while read -r u; do [ -n "$u" ] || continue; echo "== $u"; c=$(curl -sSL --max-time 40 -o /tmp/k -w '%{http_code}' "$u" 2>&1); echo "    http $c"; [ "${c: -3}" = 200 ] && fp /tmp/k; done <<L
https://packages.microsoft.com/keys/microsoft.asc
https://packages.microsoft.com/keys/microsoft-2025.asc
https://packages.microsoft.com/rhel/10/prod/repodata/repomd.xml.key
https://packages.microsoft.com/yumrepos/edge/repodata/repomd.xml.key
https://packages.microsoft.com/yumrepos/vscode/repodata/repomd.xml.key
https://dl.google.com/linux/linux_signing_key.pub
https://download.docker.com/linux/centos/gpg
https://download.docker.com/linux/rhel/gpg
https://download.docker.com/linux/fedora/gpg
https://download.docker.com/linux/debian/gpg
https://download.docker.com/linux/ubuntu/gpg
https://rpm.releases.hashicorp.com/gpg
https://apt.releases.hashicorp.com/gpg
https://cli.github.com/packages/githubcli-archive-keyring.asc
https://cli.github.com/packages/githubcli-archive-keyring.gpg
https://rpm.grafana.com/gpg.key
https://apt.grafana.com/gpg.key
https://repository.netdata.cloud/netdatabot.gpg.key
https://brave-browser-rpm-release.s3.brave.com/brave-core.asc
https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg
https://packages.adoptium.net/artifactory/api/gpg/key/public
https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-7
https://archives.fedoraproject.org/pub/archive/epel/RPM-GPG-KEY-EPEL-7
https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-8
https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-9
https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-10
https://rpms.remirepo.net/RPM-GPG-KEY-remi
https://rpms.remirepo.net/RPM-GPG-KEY-remi2018
https://rpms.remirepo.net/RPM-GPG-KEY-remi2021
https://rpms.remirepo.net/RPM-GPG-KEY-remi2024
https://rpms.remirepo.net/RPM-GPG-KEY-remi2025
https://rpms.remirepo.net/RPM-GPG-KEY-remi2026
https://rpmfusion.org/keys?action=AttachFile&do=get&target=RPM-GPG-KEY-rpmfusion-free-el-9
https://rpmfusion.org/keys?action=AttachFile&do=get&target=RPM-GPG-KEY-rpmfusion-free-el-10
https://rpmfusion.org/keys?action=AttachFile&do=get&target=RPM-GPG-KEY-rpmfusion-free-fedora-2020
https://www.elrepo.org/RPM-GPG-KEY-elrepo.org
https://www.elrepo.org/RPM-GPG-KEY-v2-elrepo.org
https://download.postgresql.org/pub/repos/yum/keys/PGDG-RPM-GPG-KEY-RHEL
https://download.postgresql.org/pub/repos/yum/keys/PGDG-RPM-GPG-KEY-Fedora
https://download.postgresql.org/pub/repos/yum/keys/PGDG-RPM-GPG-KEY-AARCH64-RHEL
https://www.postgresql.org/media/keys/ACCC4CF8.asc
https://packages.sury.org/php/apt.gpg
https://deb.nodesource.com/gpgkey/nodesource.gpg.key
https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key
https://deb.freexian.com/extended-lts/archive-key.gpg
https://ftp.gwdg.de/pub/linux/misc/packman/suse/openSUSE_Leap_16.0/Essentials/repodata/repomd.xml.key
https://ftp.gwdg.de/pub/linux/misc/packman/suse/openSUSE_Leap_16.1/Essentials/repodata/repomd.xml.key
https://ftp.gwdg.de/pub/linux/misc/packman/suse/openSUSE_Tumbleweed/Essentials/repodata/repomd.xml.key
https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0x14AA40EC0831756756D7F66C4F4EA0AAE5267A6C
https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0xB8DC7E53946656EFBCE4C1DD71DAEAAB4AD4CAB6
https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0xF23C5A6CF475977595C89F51BA6932366A755776
L
echo "== flathub"; curl -sSL https://dl.flathub.org/repo/flathub.flatpakrepo | tee /tmp/f | grep -v GPGKey; sed -n 's/^GPGKey=//p' /tmp/f | base64 -d > /tmp/k; fp /tmp/k
for p in ondrej/php deadsnakes/ppa; do echo "== ppa $p"; curl -sS "https://api.launchpad.net/1.0/~${p%/*}/+archive/ubuntu/${p#*/}" | tr ',' '\n' | grep signing_key; done
for u in https://download.docker.com/linux/centos/docker-ce.repo https://download.docker.com/linux/fedora/docker-ce.repo https://rpm.releases.hashicorp.com/RHEL/hashicorp.repo https://rpm.releases.hashicorp.com/fedora/hashicorp.repo https://rpm.releases.hashicorp.com/AmazonLinux/hashicorp.repo https://cli.github.com/packages/rpm/gh-cli.repo https://brave-browser-rpm-release.s3.brave.com/brave-browser.repo https://packages.microsoft.com/config/sles/15/prod.repo https://packages.microsoft.com/config/opensuse/15/prod.repo https://packages.microsoft.com/config/sles/16/prod.repo https://packages.microsoft.com/config/opensuse/16/prod.repo; do echo "== $u"; curl -sSL --max-time 30 "$u" | grep -v '^$' | head -14; done
sudo apt-get -qq update >/dev/null 2>&1; sudo apt-get -qq install -y rpm >/dev/null 2>&1
for u in https://dl.fedoraproject.org/pub/epel/epel-release-latest-{8,9,10}.noarch.rpm https://dl.fedoraproject.org/pub/epel/epel-next-release-latest-9.noarch.rpm https://archives.fedoraproject.org/pub/archive/epel/7/x86_64/Packages/e/epel-release-7-14.noarch.rpm https://rpms.remirepo.net/enterprise/remi-release-{7,8,9,10}.rpm https://rpms.remirepo.net/fedora/remi-release-{44,45,46}.rpm https://packages.microsoft.com/config/rhel/{7,8,9,10}/packages-microsoft-prod.rpm https://packages.microsoft.com/config/amazonlinux/2023/packages-microsoft-prod.rpm https://packages.microsoft.com/config/fedora/{43,44,45}/packages-microsoft-prod.rpm https://www.elrepo.org/elrepo-release-{8.el8,9.el9,10.el10}.elrepo.noarch.rpm https://mirrors.rpmfusion.org/free/el/rpmfusion-free-release-{7,8,9,10}.noarch.rpm https://mirrors.rpmfusion.org/nonfree/el/rpmfusion-nonfree-release-{9,10}.noarch.rpm https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-{44,45,46}.noarch.rpm https://download.postgresql.org/pub/repos/yum/reporpms/EL-{8,9,10}-x86_64/pgdg-redhat-repo-latest.noarch.rpm https://download.postgresql.org/pub/repos/yum/reporpms/EL-9-aarch64/pgdg-redhat-repo-latest.noarch.rpm https://download.postgresql.org/pub/repos/yum/reporpms/F-{44,45}-x86_64/pgdg-fedora-repo-latest.noarch.rpm; do printf '%s : ' "$u"; c=$(curl -sSL --max-time 60 -o /tmp/r.rpm -w '%{http_code}' "$u" 2>&1); [ "${c: -3}" = 200 ] && { LC_ALL=C rpm -Kv /tmp/r.rpm 2>&1 | grep -i "key ID\|fingerprint" | sort -u | tr '\n' ' '; echo; } || echo "http $c"; done
for d in debian/12 debian/13 ubuntu/24.04 ubuntu/26.04 ubuntu/22.04; do echo "== $d"; curl -sSL --max-time 30 -o /tmp/m.deb https://packages.microsoft.com/config/$d/packages-microsoft-prod.deb && dpkg-deb -c /tmp/m.deb | awk '{print $6}' | grep -v '/$'; rm -rf /tmp/mx; dpkg-deb -x /tmp/m.deb /tmp/mx 2>/dev/null; cat /tmp/mx/etc/apt/sources.list.d/* 2>/dev/null; for k in $(find /tmp/mx -name '*.gpg' -o -name '*.asc'); do fp $k; done; done
exit 0
