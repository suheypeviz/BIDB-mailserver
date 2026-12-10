#!/bin/bash
set -e

# ==============================================================================
# UBUNTU 22.04 DOGRUDAN SMTP MAIL SUNUCUSU VE SECURITY GATEWAY KURULUM BETIGI (v5)
# Bilesenler: Postfix (Direct SMTP), Dovecot, Roundcube, Rspamd (DKIM + ClamAV),
#             Let's Encrypt (Certbot), Fail2Ban, UFW
# ==============================================================================

if [ "$EUID" -ne 0 ]; then
  echo "Lutfen bu betigi root olarak (sudo bash ...) calistirin."
  exit 1
fi

echo "=================================================================="
echo "   Mail Altyapisi & Gateway Otomatik Kurulum Sihirbazi (v5)"
echo "=================================================================="

read -p "Ana Alan Adi (orn: suheypeviz.com.tr): " DOMAIN
DOMAIN=${DOMAIN:-suheypeviz.com.tr}

read -p "Mail Sunucu Hostname (orn: mail.$DOMAIN): " HOSTNAME
HOSTNAME=${HOSTNAME:-mail.$DOMAIN}

read -p "Guvenilir Ek IP / Ag Blogu (opsiyonel, bos birakilabilir): " EXTRA_NET
if [ -n "$EXTRA_NET" ]; then
  MYNETWORKS="127.0.0.0/8 [::1]/128 $EXTRA_NET"
else
  MYNETWORKS="127.0.0.0/8 [::1]/128"
fi

read -p "Ilk Mail Kullanicisi (orn: ayse): " MAIL_USER
MAIL_USER=${MAIL_USER:-ayse}

read -s -p "$MAIL_USER Kullanicisi Icin Sifre Belirleyin: " MAIL_PASS
echo ""
if [ -z "$MAIL_PASS" ]; then
  echo "Hata: Kullanici sifresi bos birakilamaz."
  exit 1
fi

read -s -p "Rspamd Web Paneli Icin Sifre Belirleyin: " RSPAMD_PASS
echo ""
if [ -z "$RSPAMD_PASS" ]; then
  echo "Hata: Rspamd sifresi bos birakilamaz."
  exit 1
fi

read -p "Let's Encrypt SSL Sertifikasi Alinsin mi? (e/h) [e]: " USE_LE
USE_LE=${USE_LE:-e}

read -p "Mevcut SSH Portu (Fail2Ban & UFW icin, varsayilan 22667): " SSH_PORT
SSH_PORT=${SSH_PORT:-22667}

read -p "Rspamd Web Panel Portu (11334) UFW uzerinden disariya acilsin mi? (e/h) [h]: " OPEN_RSPAMD_PORT
OPEN_RSPAMD_PORT=${OPEN_RSPAMD_PORT:-h}

# Hostname ayarlama
hostnamectl set-hostname "$HOSTNAME"

# --- 1. PAKET KURULUMLARI (NON-INTERACTIVE) ---
echo "[1/9] Sistem guncelleniyor ve gerekli paketler kuruluyor..."
export DEBIAN_FRONTEND=noninteractive

debconf-set-selections <<< "postfix postfix/mailname string $DOMAIN"
debconf-set-selections <<< "postfix postfix/main_mailer_type string 'Internet Site'"
debconf-set-selections <<< "roundcube-core roundcube/dbconfig-install boolean true"
debconf-set-selections <<< "roundcube-core roundcube/database-type select sqlite3"

apt-get update
apt-get install -y postfix postfix-pcre dovecot-core dovecot-imapd dovecot-lmtpd \
    apache2 php libapache2-mod-php php-sqlite3 php-intl php-mbstring php-xml php-curl \
    roundcube roundcube-core roundcube-sqlite3 \
    rspamd clamav clamav-daemon redis-server openssl \
    certbot python3-certbot-apache fail2ban ufw

# --- 2. GUVENLIK DUVARI (UFW) YAPILANDIRMASI ---
echo "[2/9] UFW guvenlik duvari kurallari ayarlaniyor..."
ufw allow "$SSH_PORT"/tcp
ufw allow 25/tcp
ufw allow 80/tcp
ufw allow 443/tcp
ufw allow 143/tcp
ufw allow 587/tcp
ufw allow 993/tcp
if [[ "$OPEN_RSPAMD_PORT" =~ ^[EeYy]$ ]]; then
    ufw allow 11334/tcp
fi
ufw --force enable

# --- 3. SSL / TLS SERTIFIKASI YAPILANDIRMASI ---
echo "[3/9] SSL/TLS sertifikasi hazirlaniyor..."
SSL_CERT="/etc/ssl/certs/postfix-relay.crt"
SSL_KEY="/etc/ssl/private/postfix-relay.key"

openssl req -new -x509 -days 3650 -nodes \
    -out "$SSL_CERT" \
    -keyout "$SSL_KEY" \
    -subj "/C=TR/ST=Istanbul/L=Istanbul/O=MailServer/CN=$HOSTNAME"
chmod 600 "$SSL_KEY"

if [[ "$USE_LE" =~ ^[EeYy]$ ]]; then
    echo "Let's Encrypt sertifikasi talep ediliyor ($HOSTNAME)..."
    a2enmod ssl rewrite headers
    cat <<EOF > /etc/apache2/sites-available/000-default.conf
<VirtualHost *:80>
    ServerName $HOSTNAME
    DocumentRoot /var/www/html
    ErrorLog \${APACHE_LOG_DIR}/error.log
    CustomLog \${APACHE_LOG_DIR}/access.log combined
</VirtualHost>
EOF
    systemctl restart apache2

    if certbot --apache -d "$HOSTNAME" --non-interactive --agree-tos -m "$MAIL_USER@$DOMAIN" --redirect; then
        SSL_CERT="/etc/letsencrypt/live/$HOSTNAME/fullchain.pem"
        SSL_KEY="/etc/letsencrypt/live/$HOSTNAME/privkey.pem"
        echo "Let's Encrypt sertifikasi basariyla alindi."
    else
        echo "UYARI: Let's Encrypt sertifikasi alinamadi (DNS henuz yayilmamis olabilir)."
        echo "Kurulum self-signed sertifika ile devam edecek."
    fi
fi

# --- 4. DOVECOT YAPILANDIRMASI ---
echo "[4/9] Dovecot SASL, IMAPS ve Maildir yapilandiriliyor..."
sed -i 's|^#*mail_location =.*|mail_location = maildir:~/Maildir|' /etc/dovecot/conf.d/10-mail.conf
sed -i 's|^#*disable_plaintext_auth =.*|disable_plaintext_auth = no|' /etc/dovecot/conf.d/10-auth.conf
sed -i 's|^auth_mechanisms =.*|auth_mechanisms = plain login|' /etc/dovecot/conf.d/10-auth.conf

sed -i "s|^#*ssl =.*|ssl = yes|" /etc/dovecot/conf.d/10-ssl.conf
sed -i "s|^#*ssl_cert =.*|ssl_cert = <$SSL_CERT|" /etc/dovecot/conf.d/10-ssl.conf
sed -i "s|^#*ssl_key =.*|ssl_key = <$SSL_KEY|" /etc/dovecot/conf.d/10-ssl.conf

cat <<EOF > /etc/dovecot/conf.d/10-master.conf
service imap-login {
  inet_listener imap {
    port = 143
  }
  inet_listener imaps {
    port = 993
    ssl = yes
  }
}
service auth {
  unix_listener /var/spool/postfix/private/auth {
    mode = 0660
    user = postfix
    group = postfix
  }
}
EOF

# --- 5. POSTFIX DOGRUDAN SMTP YAPILANDIRMASI ---
echo "[5/9] Postfix (Direct SMTP) ve Submission yapilandiriliyor..."
newaliases

cat <<EOF > /etc/postfix/main.cf
myhostname = $HOSTNAME
mydomain = $DOMAIN
myorigin = \$mydomain
mydestination = \$myhostname, localhost.\$mydomain, localhost, \$mydomain
mynetworks = $MYNETWORKS
alias_maps = hash:/etc/aliases
alias_database = hash:/etc/aliases
inet_interfaces = all
inet_protocols = ipv4
home_mailbox = Maildir/
maillog_file = /var/log/mail.log
biff = no
append_dot_mydomain = no
recipient_delimiter = +
compatibility_level = 3.6
smtpd_banner = \$myhostname ESMTP

# Gelen ve Giden TLS Ayarlari
smtpd_tls_cert_file = $SSL_CERT
smtpd_tls_key_file = $SSL_KEY
smtpd_tls_security_level = may
smtpd_tls_auth_only = no
smtp_tls_security_level = may
smtp_tls_CAfile = /etc/ssl/certs/ca-certificates.crt
smtp_tls_loglevel = 1

# Dovecot SASL Kimlik Dogrulama
smtpd_sasl_type = dovecot
smtpd_sasl_path = private/auth
smtpd_sasl_auth_enable = yes
broken_sasl_auth_clients = yes

# Gonderim ve Relay Guvenlik Kisitlamalari (Open Relay Korumasi)
smtpd_helo_required = yes
smtpd_recipient_restrictions = permit_mynetworks, permit_sasl_authenticated, reject_unauth_destination
smtpd_relay_restrictions = permit_mynetworks, permit_sasl_authenticated, defer_unauth_destination

# Rspamd Gateway Entegrasyonu
smtpd_milters = inet:localhost:11332
non_smtpd_milters = inet:localhost:11332
milter_protocol = 6
milter_mail_macros = i {mail_addr} {client_addr} {client_name} {auth_authen}
milter_default_action = accept
EOF

sed -i '/^# === CUSTOM SUBMISSION ===/,$d' /etc/postfix/master.cf
cat <<EOF >> /etc/postfix/master.cf

# === CUSTOM SUBMISSION ===
submission inet n       -       y       -       -       smtpd
  -o syslog_name=postfix/submission
  -o smtpd_tls_security_level=may
  -o smtpd_sasl_auth_enable=yes
  -o smtpd_tls_auth_only=no
  -o smtpd_reject_unlisted_recipient=no
  -o smtpd_client_restrictions=permit_sasl_authenticated,reject
  -o smtpd_relay_restrictions=permit_sasl_authenticated,reject
EOF

# --- 6. ILK MAIL KULLANICISI OLUSTURMA ---
echo "[6/9] Ilk mail kullanicisi ($MAIL_USER@$DOMAIN) olusturuluyor..."
if ! id "$MAIL_USER" &>/dev/null; then
    useradd -m -s /bin/bash "$MAIL_USER"
fi
echo "$MAIL_USER:$MAIL_PASS" | chpasswd
mkdir -p /home/$MAIL_USER/Maildir/{cur,new,tmp}
chown -R $MAIL_USER:$MAIL_USER /home/$MAIL_USER/Maildir
chmod -R 700 /home/$MAIL_USER/Maildir

# --- 7. ROUNDCUBE & APACHE YAPILANDIRMASI ---
echo "[7/9] Roundcube ve Apache yapilandiriliyor..."
sed -i 's|^[[:space:]]*#[[:space:]]*Alias /roundcube|Alias /roundcube|' /etc/apache2/conf-available/roundcube.conf
a2enconf roundcube

sed -i '/^\/\/ === CUSTOM ROUNDCUBE CONFIG ===/,$d' /etc/roundcube/config.inc.php
cat <<EOF >> /etc/roundcube/config.inc.php

// === CUSTOM ROUNDCUBE CONFIG ===
\$config['imap_host'] = 'localhost:143';
\$config['smtp_host'] = 'localhost:587';
\$config['smtp_user'] = '%u';
\$config['smtp_pass'] = '%p';
\$config['mail_domain'] = '$DOMAIN';
\$config['smtp_conn_options'] = [
    'ssl' => [
        'verify_peer'       => false,
        'verify_peer_name'  => false,
        'allow_self_signed' => true,
    ],
];
EOF

# --- 8. RSPAMD, CLAMAV VE DKIM IMZALAMA YAPILANDIRMASI ---
echo "[8/9] Rspamd, ClamAV ve DKIM yapilandiriliyor..."
systemctl stop clamav-freshclam || true
freshclam || true
systemctl enable --now clamav-freshclam clamav-daemon

RSPAMD_HASH=$(rspamadm pw -p "$RSPAMD_PASS")

cat <<EOF > /etc/rspamd/local.d/worker-controller.inc
password = "$RSPAMD_HASH";
bind_socket = "0.0.0.0:11334";
EOF

echo 'local_addrs = "";' > /etc/rspamd/local.d/options.inc
echo 'discard_on_reject = true;' > /etc/rspamd/local.d/worker-proxy.inc

cat <<EOF > /etc/rspamd/local.d/antivirus.conf
clamav {
  action = "reject";
  message = '\${SCANNER}: virus found: "\${VIRUS}"';
  symbol = "CLAM_VIRUS";
  type = "clamav";
  log_clean = true;
  servers = "/var/run/clamav/clamd.ctl";
  scan_mime_parts = true;
  scan_text_mime = true;
}
EOF

cat <<EOF > /etc/rspamd/local.d/force_actions.conf
rules {
  VIRUS_REJECT {
    action = "reject";
    expression = "CLAM_VIRUS";
    message = "Virus detected by ClamAV - Discarded";
    require_action = ["no action", "greylist", "add header", "rewrite subject"];
  }
}
EOF

cat <<EOF > /etc/rspamd/local.d/settings.conf
authenticated {
  id = "authenticated";
  priority = high;
  authenticated = yes;
  apply {
    actions {
      reject = 20.0;
      discard = 15.0;
      add_header = 6.0;
      greylist = 4.0;
    }
  }
}
EOF

mkdir -p /var/lib/rspamd/dkim
DKIM_KEY="/var/lib/rspamd/dkim/${DOMAIN}.mail.key"
DKIM_DNS_RAW="/root/dkim_${DOMAIN}_raw.txt"
DKIM_DNS_SINGLE="/root/dkim_${DOMAIN}_single_line.txt"

if [ ! -f "$DKIM_KEY" ]; then
    rspamadm dkim_keygen -s 'mail' -b 2048 -d "$DOMAIN" -k "$DKIM_KEY" > "$DKIM_DNS_RAW"
    grep -oE '"[^"]*"' "$DKIM_DNS_RAW" | tr -d '"' | tr -d '\n' > "$DKIM_DNS_SINGLE"
    echo "" >> "$DKIM_DNS_SINGLE"
fi

chown -R _rspamd:_rspamd /var/lib/rspamd/dkim
chmod 440 "$DKIM_KEY"

cat <<EOF > /etc/rspamd/local.d/dkim_signing.conf
path = "/var/lib/rspamd/dkim/\$domain.\$selector.key";
selector = "mail";
allow_envfrom_empty = true;
allow_hdrfrom_mismatch = false;
allow_hdrfrom_multiple = false;
allow_username_mismatch = true;
sign_authenticated = true;
sign_local = true;
use_domain = "header";
use_esld = true;
EOF

# --- 9. LOG DOSYALARI VE FAIL2BAN YAPILANDIRMASI ---
echo "[9/9] Log dosyalari olusturuluyor ve Fail2Ban yapilandiriliyor..."
touch /var/log/mail.log
chown syslog:adm /var/log/mail.log 2>/dev/null || chown root:adm /var/log/mail.log
chmod 640 /var/log/mail.log

mkdir -p /var/log/roundcube
touch /var/log/roundcube/errors.log
chown -R www-data:www-data /var/log/roundcube

cat <<EOF > /etc/fail2ban/jail.local
[DEFAULT]
bantime  = 1h
findtime = 10m
maxretry = 5
ignoreip = $MYNETWORKS

[sshd]
enabled  = true
port     = $SSH_PORT
logpath  = %(sshd_log)s
backend  = %(sshd_backend)s

[postfix]
enabled  = true
port     = smtp,465,submission
logpath  = /var/log/mail.log
backend  = auto

[postfix-sasl]
enabled  = true
port     = smtp,465,submission,imap,imaps
logpath  = /var/log/mail.log
backend  = auto

[dovecot]
enabled  = true
port     = pop3,pop3s,imap,imaps,submission,465,sieve
logpath  = /var/log/mail.log
backend  = auto

[roundcube-auth]
enabled  = true
port     = http,https
logpath  = /var/log/roundcube/errors.log
backend  = auto
EOF

# --- SERVISLERI DOGRULAMA VE YENIDEN BASLATMA ---
echo "Yapilandirmalar dogrulaniyor ve tum servisler yeniden baslatiliyor..."
postfix check
rspamadm configtest

systemctl enable --now redis-server rspamd dovecot postfix apache2 fail2ban
systemctl restart redis-server rspamd dovecot postfix apache2

sleep 2
systemctl restart fail2ban

IP_ADDR=$(hostname -I | awk '{print $1}')
echo "=================================================================="
echo " KURULUM BASARIYLA TAMAMLANDI!"
echo "------------------------------------------------------------------"
echo " Sunucu Hostname   : $HOSTNAME ($IP_ADDR)"
echo " Roundcube Webmail : https://$HOSTNAME/roundcube"
echo " Rspamd Gateway    : http://$IP_ADDR:11334 (SSH tunel veya UFW ile)"
echo " Ilk Kullanici     : $MAIL_USER@$DOMAIN"
echo " Fail2Ban Durumu   : $(fail2ban-client status | tr '\n' ' ')"
echo "------------------------------------------------------------------"
echo " DNS PANELINIZE EKLEMENIZ GEREKEN KAYITLAR:"
echo " 1. A     : mail               -> $IP_ADDR"
echo " 2. MX    : @                  -> 10 $HOSTNAME"
echo " 3. PTR   : $IP_ADDR           -> $HOSTNAME (Saglayici panel/destek)"
echo " 4. TXT   : @                  -> v=spf1 a mx ip4:$IP_ADDR ~all"
echo " 5. TXT   : mail               -> v=spf1 ip4:$IP_ADDR -all"
echo " 6. TXT   : _dmarc             -> v=DMARC1; p=none; rua=mailto:postmaster@$DOMAIN"
echo " 7. TXT   : mail._domainkey    -> Asagidaki tek satirlik DKIM kaydi:"
echo "------------------------------------------------------------------"
if [ -f "$DKIM_DNS_SINGLE" ]; then
    cat "$DKIM_DNS_SINGLE"
fi
echo "=================================================================="
