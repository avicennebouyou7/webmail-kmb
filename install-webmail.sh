#!/bin/bash
# =====================================================================
#  Installation complète du webmail : Postfix + Dovecot + Roundcube + Nginx
#  Domaine : kenfack-moussavou-bouyou.test
#
#  Utilisation (sur Ubuntu, avec Nginx/MariaDB/PHP déjà ou pas installés) :
#     sudo bash install-webmail.sh
#  Avec ton propre logo (PNG, JPG ou SVG) :
#     sudo bash install-webmail.sh /chemin/vers/logo.png
# =====================================================================
set -e

DOMAIN="kenfack-moussavou-bouyou.test"
MAILHOST="mail.$DOMAIN"
WEBHOST="webmail.$DOMAIN"
MAIL_USERS="kenfack moussavou bouyou"
MAIL_PASS="Mail2026"
RC_VERSION="1.7.0"
RC_DB="roundcube"
RC_DB_USER="roundcube"
RC_DB_PASS="Round2026"
RC_DIR="/var/www/webmail"
LOGO_SRC="$1"

if [ "$EUID" -ne 0 ]; then echo "Lance avec sudo : sudo bash $0"; exit 1; fi
if [ -n "$LOGO_SRC" ] && [ ! -f "$LOGO_SRC" ]; then echo "Logo introuvable : $LOGO_SRC"; exit 1; fi
step() { echo; echo "==> $*"; }

step "1/9 Nom de la machine et résolution des noms"
hostnamectl set-hostname "$MAILHOST"
sed -i "/$DOMAIN/d" /etc/hosts
echo "127.0.0.1 $MAILHOST $WEBHOST $DOMAIN" >> /etc/hosts

step "2/9 Installation des paquets (peut durer quelques minutes)"
export DEBIAN_FRONTEND=noninteractive
echo "postfix postfix/main_mailer_type select Internet Site" | debconf-set-selections
echo "postfix postfix/mailname string $MAILHOST" | debconf-set-selections
apt-get update
apt-get install -y nginx mariadb-server \
  php-fpm php-cli php-mysql php-mbstring php-xml php-intl php-zip php-curl php-gd \
  postfix dovecot-imapd dovecot-lmtpd curl tar openssl

step "3/9 Configuration de Postfix (SMTP)"
postconf -e "myhostname = $MAILHOST"
postconf -e "mydomain = $DOMAIN"
postconf -e 'myorigin = $mydomain'
postconf -e 'mydestination = $myhostname, $mydomain, localhost'
postconf -e "home_mailbox = Maildir/"
postconf -e "inet_interfaces = loopback-only"
postconf -e "inet_protocols = ipv4"
systemctl enable --now postfix
systemctl restart postfix

step "4/9 Création des comptes mail"
for u in $MAIL_USERS; do
  id -u "$u" >/dev/null 2>&1 || useradd -m -s /usr/sbin/nologin "$u"
  echo "$u:$MAIL_PASS" | chpasswd
done

step "5/9 Configuration de Dovecot (IMAP, syntaxe 2.4)"
cat > /etc/dovecot/conf.d/99-webmail.conf <<'EOF'
mail_driver = maildir
mail_path = ~/Maildir
mail_inbox_path = ~/Maildir
auth_allow_cleartext = yes
ssl = no

passdb pam {
}

userdb passwd {
}
EOF
doveconf -n > /dev/null
systemctl enable --now dovecot
systemctl restart dovecot

step "6/9 Base de données MariaDB pour Roundcube"
systemctl enable --now mariadb
mysql -e "CREATE DATABASE IF NOT EXISTS $RC_DB CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
          CREATE USER IF NOT EXISTS '$RC_DB_USER'@'localhost' IDENTIFIED BY '$RC_DB_PASS';
          GRANT ALL PRIVILEGES ON $RC_DB.* TO '$RC_DB_USER'@'localhost';
          FLUSH PRIVILEGES;"

step "7/9 Téléchargement et configuration de Roundcube $RC_VERSION"
if [ ! -f "$RC_DIR/index.php" ] && [ ! -f "$RC_DIR/public_html/index.php" ]; then
  mkdir -p "$RC_DIR"
  curl -fL "https://github.com/roundcube/roundcubemail/releases/download/$RC_VERSION/roundcubemail-$RC_VERSION-complete.tar.gz" -o /tmp/roundcube.tar.gz
  tar -xzf /tmp/roundcube.tar.gz -C "$RC_DIR" --strip-components=1
fi
if [ -z "$(mysql -N -e "SHOW TABLES FROM $RC_DB LIKE 'users'")" ]; then
  mysql "$RC_DB" < "$RC_DIR/SQL/mysql.initial.sql"
fi
if [ ! -f "$RC_DIR/config/config.inc.php" ]; then
  cat > "$RC_DIR/config/config.inc.php" <<EOF
<?php
\$config['db_dsnw'] = 'mysql://$RC_DB_USER:$RC_DB_PASS@localhost/$RC_DB';
\$config['imap_host'] = 'localhost:143';
\$config['smtp_host'] = 'localhost:25';
\$config['smtp_user'] = '';
\$config['smtp_pass'] = '';
\$config['mail_domain'] = '$DOMAIN';
\$config['product_name'] = 'KMB Webmail';
\$config['language'] = 'fr_FR';
\$config['plugins'] = [];
\$config['des_key'] = '$(openssl rand -hex 12)';
EOF
fi

step "8/9 Logo personnalisé"
LOGO_DST="$RC_DIR/skins/elastic/images/logo.svg"
[ -f "$LOGO_DST.orig" ] || cp "$LOGO_DST" "$LOGO_DST.orig"
if [ -n "$LOGO_SRC" ]; then
  MIME=$(file -b --mime-type "$LOGO_SRC")
  case "$MIME" in
    image/svg+xml) cp "$LOGO_SRC" "$LOGO_DST" ;;
    image/png|image/jpeg|image/gif|image/webp)
      DIM=$(file -b "$LOGO_SRC" | grep -oE '[0-9]+ ?x ?[0-9]+' | tail -1 | tr -d ' ')
      W=${DIM%x*}; H=${DIM#*x}
      [ -n "$W" ] && [ -n "$H" ] && [ "$W" != "$DIM" ] || { W=200; H=200; }
      B64=$(base64 -w0 "$LOGO_SRC")
      cat > "$LOGO_DST" <<EOF
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 $W $H" width="$W" height="$H"><image href="data:$MIME;base64,$B64" x="0" y="0" width="$W" height="$H"/></svg>
EOF
      ;;
    *) echo "Format de logo non géré : $MIME"; exit 1 ;;
  esac
else
  cat > "$LOGO_DST" <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 200" width="200" height="200">
  <defs>
    <linearGradient id="g" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#2563EB"/>
      <stop offset="1" stop-color="#0F2A6B"/>
    </linearGradient>
  </defs>
  <rect x="8" y="8" width="184" height="184" rx="42" fill="url(#g)"/>
  <rect x="38" y="48" width="124" height="84" rx="11" fill="#FFFFFF"/>
  <path d="M44 58 L100 101 L156 58" fill="none" stroke="#2563EB" stroke-width="9" stroke-linecap="round" stroke-linejoin="round"/>
  <circle cx="152" cy="50" r="17" fill="#F59E0B" stroke="#0F2A6B" stroke-width="5"/>
  <text x="100" y="170" text-anchor="middle" font-family="Arial, Helvetica, sans-serif" font-weight="700" font-size="27" fill="#FFFFFF" letter-spacing="3">K·M·B</text>
</svg>
EOF
fi
chown -R www-data:www-data "$RC_DIR"

step "9/9 Configuration de Nginx"
systemctl enable --now php*-fpm 2>/dev/null || true
PHPSOCK=$(ls /run/php/php[0-9]*-fpm.sock | head -n1)
ROOT="$RC_DIR"; [ -d "$ROOT/public_html" ] && ROOT="$ROOT/public_html"
cat > /etc/nginx/sites-available/webmail <<'EOF'
server {
    listen 80;
    server_name @@WEBHOST@@;
    root @@ROOT@@;
    index index.php;
    client_max_body_size 20M;

    location / { try_files $uri $uri/ =404; }

    location ~ \.php(/|$) {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:@@PHPSOCK@@;
    }

    location ~ ^/(config|temp|logs|SQL|bin|vendor)/ { deny all; }
    location ~ /\. { deny all; }
}
EOF
sed -i "s|@@WEBHOST@@|$WEBHOST|; s|@@ROOT@@|$ROOT|; s|@@PHPSOCK@@|$PHPSOCK|" /etc/nginx/sites-available/webmail
ln -sf /etc/nginx/sites-available/webmail /etc/nginx/sites-enabled/webmail
nginx -t
systemctl enable --now nginx
systemctl reload nginx

echo
echo "================ VÉRIFICATIONS ================"
doveadm auth test moussavou "$MAIL_PASS" || echo "!! Authentification Dovecot en échec"
printf "Subject: Test installation\n\nBonjour, le serveur mail fonctionne.\n" | sendmail "bouyou@$DOMAIN"
sleep 2
ls /home/bouyou/Maildir/new | head -n 3
CODE=$(curl -s -o /dev/null -w "%{http_code}" "http://$WEBHOST/")
echo "Page de connexion du webmail : HTTP $CODE (200 attendu)"
echo
echo "Terminé. Ouvre http://$WEBHOST dans Firefox"
echo "Comptes : kenfack / moussavou / bouyou   Mot de passe : $MAIL_PASS"
