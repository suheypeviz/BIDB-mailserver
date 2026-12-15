#!/bin/bash
set -e

# ==============================================================================
# DIRECT SMTP MAIL SERVER NEW USER ADDITION SCRIPT (v3)
# ==============================================================================

if [ "$EUID" -ne 0 ]; then
  echo "Error: Please run this script with sudo (e.g., sudo ./mail_doc_add_user_v3.sh)"
  exit 1
fi

echo "=================================================================="
echo "   New Mail User Creation Wizard (Direct SMTP)"
echo "=================================================================="

# Prompt the user if not provided as parameters
USERNAME=$1
PASSWORD=$2

if [ -z "$USERNAME" ]; then
    read -p "New Username (e.g., mehmet): " USERNAME
fi

if [ -z "$USERNAME" ]; then
    echo "Error: Username cannot be empty!"
    exit 1
fi

# Username format check (only lowercase letters, digits, dot, underscore, hyphen)
if ! [[ "$USERNAME" =~ ^[a-z0-9._-]+$ ]]; then
    echo "Error: Username can only contain lowercase letters, digits, dot (.), hyphen (-), or underscore (_)!"
    exit 1
fi

if id "$USERNAME" &>/dev/null; then
    echo "Error: A user named '$USERNAME' already exists on the system!"
    exit 1
fi

if [ -z "$PASSWORD" ]; then
    read -s -p "User Password: " PASSWORD
    echo ""
fi

if [ -z "$PASSWORD" ]; then
    echo "Error: Password cannot be empty!"
    exit 1
fi

# Fetch Domain and Hostname info from existing Postfix configuration
DOMAIN=$(postconf -h mydomain 2>/dev/null || hostname -d)
HOSTNAME=$(postconf -h myhostname 2>/dev/null || hostname -f)

if [ -z "$DOMAIN" ]; then
    read -p "Domain not found, please enter it (e.g., suheypeviz.com.tr): " DOMAIN
fi

# 1. Create the system user and set their password
echo "[1/3] Creating system user ($USERNAME)..."
useradd -m -s /bin/bash "$USERNAME"
echo "$USERNAME:$PASSWORD" | chpasswd

# 2. Prepare Maildir directory structure (compatible with Dovecot & Postfix)
echo "[2/3] Configuring Maildir mailbox..."
mkdir -p /home/"$USERNAME"/Maildir/{cur,new,tmp}
chown -R "$USERNAME":"$USERNAME" /home/"$USERNAME"/Maildir
chmod -R 700 /home/"$USERNAME"/Maildir

# 3. Postfix & Dovecot service check
echo "[3/3] Verifying service status..."
systemctl is-active --quiet postfix || systemctl restart postfix
systemctl is-active --quiet dovecot || systemctl restart dovecot

echo "=================================================================="
echo " USER CREATED SUCCESSFULLY!"
echo "------------------------------------------------------------------"
echo " Email Address  : $USERNAME@$DOMAIN"
echo " Username       : $USERNAME"
echo " Webmail        : https://$HOSTNAME/roundcube"
echo " IMAP / SMTP    : $HOSTNAME (IMAP: 993 SSL / SMTP: 587 STARTTLS)"
echo "=================================================================="
```[cite: 1]
