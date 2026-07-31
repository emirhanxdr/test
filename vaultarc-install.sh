#!/usr/bin/env bash
#
# =====================================================================
#  VaultArc Backup & Replication â€” Ubuntu installer
#
#  One command turns a clean Ubuntu 22.04/24.04 machine into a working
#  VaultArc appliance: web server, PHP, database, scheduler and firewall
#  rules. When it finishes, open http://<server-ip>/install.php and the
#  setup wizard is waiting for you with the database details already
#  created and printed on screen.
#
#  Usage
#  -----
#     wget https://raw.githubusercontent.com/OWNER/REPO/main/deploy/install.sh
#     sudo bash install.sh
#
#  Common options
#  --------------
#     --source <url|zip|dir>  where to take the application from
#     --dir <path>            install directory      (default /var/www/vaultarc)
#     --server nginx|apache   web server             (default nginx)
#     --port <n>              HTTP port              (default 80)
#     --domain <fqdn>         serve a hostname instead of the bare IP
#     --self-signed           also serve HTTPS with a self-signed certificate
#     --db-name/--db-user/--db-pass   override the generated database details
#     --no-db                 do not install or configure MariaDB
#     --update                replace the code, keep config.php and data/
#     --uninstall             remove the site, the timer and (optionally) the data
#     --yes                   never ask anything
#
#  The script is idempotent: running it twice does not break an existing
#  installation.
# =====================================================================

set -Eeuo pipefail

# --------------------------------------------------------------------
# Defaults â€” edit REPO/BRANCH once you publish the repository, or pass
# --source on the command line.
# --------------------------------------------------------------------
GITHUB_REPO="${GITHUB_REPO:-KULLANICIADI/vaultarc}"
GITHUB_BRANCH="${GITHUB_BRANCH:-main}"

APP_NAME="VaultArc Backup & Replication"
INSTALL_DIR="/var/www/vaultarc"
WEB_SERVER="nginx"
HTTP_PORT="80"
SERVER_NAME="_"
SOURCE=""
DB_NAME="vaultarc"
DB_USER="vaultarc"
DB_PASS=""
SKIP_DB="no"
SELF_SIGNED="no"
ASSUME_YES="no"
MODE="install"
CRED_FILE="/root/vaultarc-credentials.txt"

# --------------------------------------------------------------------
# Pretty output
# --------------------------------------------------------------------
if [[ -t 1 ]]; then
    C_RESET=$'\e[0m'; C_GREEN=$'\e[32m'; C_RED=$'\e[31m'
    C_YELLOW=$'\e[33m'; C_BLUE=$'\e[36m'; C_BOLD=$'\e[1m'
else
    C_RESET=""; C_GREEN=""; C_RED=""; C_YELLOW=""; C_BLUE=""; C_BOLD=""
fi

step()  { printf '\n%s==>%s %s%s%s\n' "$C_BLUE" "$C_RESET" "$C_BOLD" "$1" "$C_RESET"; }
ok()    { printf '    %sâœ“%s %s\n' "$C_GREEN" "$C_RESET" "$1"; }
warn()  { printf '    %s!%s %s\n' "$C_YELLOW" "$C_RESET" "$1"; }
die()   { printf '\n%sâœ— %s%s\n\n' "$C_RED" "$1" "$C_RESET" >&2; exit 1; }

trap 'die "Kurulum ${LINENO}. satÄ±rda durdu. YukarÄ±daki hatayÄ± okuyun. / Installation stopped at line ${LINENO}."' ERR

ask_yes_no() {
    local prompt="$1"
    local answer=""
    [[ "$ASSUME_YES" == "yes" ]] && return 0
    # No terminal (curl | bash): answer "no" rather than blocking.
    [[ -e /dev/tty ]] || return 1
    read -r -p "    $prompt [e/E/y/Y] " answer </dev/tty || return 1
    [[ "$answer" =~ ^[eEyY]$ ]]
}

# --------------------------------------------------------------------
# Arguments
# --------------------------------------------------------------------
while [[ $# -gt 0 ]]; do
    case "$1" in
        --source)      SOURCE="${2:?}"; shift 2 ;;
        --dir)         INSTALL_DIR="${2:?}"; shift 2 ;;
        --server)      WEB_SERVER="${2:?}"; shift 2 ;;
        --port)        HTTP_PORT="${2:?}"; shift 2 ;;
        --domain)      SERVER_NAME="${2:?}"; shift 2 ;;
        --db-name)     DB_NAME="${2:?}"; shift 2 ;;
        --db-user)     DB_USER="${2:?}"; shift 2 ;;
        --db-pass)     DB_PASS="${2:?}"; shift 2 ;;
        --no-db)       SKIP_DB="yes"; shift ;;
        --self-signed) SELF_SIGNED="yes"; shift ;;
        --update)      MODE="update"; shift ;;
        --uninstall)   MODE="uninstall"; shift ;;
        --yes|-y)      ASSUME_YES="yes"; shift ;;
        --repo)        GITHUB_REPO="${2:?}"; shift 2 ;;
        --branch)      GITHUB_BRANCH="${2:?}"; shift 2 ;;
        -h|--help)     sed -n '2,40p' "$0"; exit 0 ;;
        *)             die "Bilinmeyen seÃ§enek / unknown option: $1" ;;
    esac
done

[[ "$WEB_SERVER" == "nginx" || "$WEB_SERVER" == "apache" ]] || die "--server nginx veya apache olmalÄ±."
[[ $EUID -eq 0 ]] || die "Bu betiÄŸi root olarak Ã§alÄ±ÅŸtÄ±rÄ±n:  sudo bash $0"

# --------------------------------------------------------------------
# Banner + platform check
# --------------------------------------------------------------------
cat <<BANNER

  ${C_GREEN}${C_BOLD}VaultArc Backup & Replication${C_RESET}
  Ubuntu kurulum betiÄŸi / Ubuntu installer

BANNER

if [[ -r /etc/os-release ]]; then
    . /etc/os-release
    ok "Ä°ÅŸletim sistemi: ${PRETTY_NAME}"
    [[ "${ID:-}" == "ubuntu" || "${ID_LIKE:-}" == *debian* ]] \
        || warn "Bu betik Ubuntu/Debian iÃ§in yazÄ±ldÄ±; devam ediliyor."
else
    warn "/etc/os-release okunamadÄ±, devam ediliyor."
fi

# =====================================================================
#  UNINSTALL
# =====================================================================
if [[ "$MODE" == "uninstall" ]]; then
    step "KaldÄ±rÄ±lÄ±yor / Removing"
    systemctl disable --now vaultarc-worker.timer 2>/dev/null || true
    rm -f /etc/systemd/system/vaultarc-worker.timer /etc/systemd/system/vaultarc-worker.service
    systemctl daemon-reload 2>/dev/null || true
    ok "ZamanlayÄ±cÄ± kaldÄ±rÄ±ldÄ±."

    rm -f /etc/nginx/sites-enabled/vaultarc.conf /etc/nginx/sites-available/vaultarc.conf
    rm -f /etc/apache2/sites-enabled/vaultarc.conf /etc/apache2/sites-available/vaultarc.conf
    systemctl reload nginx 2>/dev/null || true
    systemctl reload apache2 2>/dev/null || true
    ok "Web sunucusu yapÄ±landÄ±rmasÄ± kaldÄ±rÄ±ldÄ±."

    if ask_yes_no "Uygulama dosyalarÄ± da silinsin mi? ($INSTALL_DIR)"; then
        rm -rf "${INSTALL_DIR:?}"
        ok "Dosyalar silindi."
    else
        warn "Dosyalar korundu: $INSTALL_DIR"
    fi

    if ask_yes_no "VeritabanÄ± ($DB_NAME) da silinsin mi? Bu iÅŸlem geri alÄ±namaz."; then
        mysql --protocol=socket -uroot -e "DROP DATABASE IF EXISTS \`${DB_NAME}\`;" 2>/dev/null || true
        ok "VeritabanÄ± silindi."
    fi
    printf '\n%sKaldÄ±rma tamamlandÄ±.%s\n\n' "$C_GREEN" "$C_RESET"
    exit 0
fi

# =====================================================================
#  1. PACKAGES
# =====================================================================
step "Paketler kuruluyor / Installing packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq

BASE_PKGS=(ca-certificates curl wget unzip tar rsync openssl cron)
PHP_PKGS=(php-fpm php-cli php-mysql php-curl php-xml php-mbstring php-zip php-intl)
[[ "$WEB_SERVER" == "nginx" ]] && WEB_PKGS=(nginx) || WEB_PKGS=(apache2 libapache2-mod-php)
DB_PKGS=()
[[ "$SKIP_DB" == "no" ]] && DB_PKGS=(mariadb-server)

apt-get install -y -qq "${BASE_PKGS[@]}" "${WEB_PKGS[@]}" "${PHP_PKGS[@]}" "${DB_PKGS[@]}" >/dev/null
ok "Paketler hazÄ±r."

PHP_BIN="$(command -v php)"
PHP_VER="$("$PHP_BIN" -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')"
ok "PHP ${PHP_VER} (${PHP_BIN})"

if ! "$PHP_BIN" -r 'exit(version_compare(PHP_VERSION, "8.0.0", ">=") ? 0 : 1);'; then
    die "PHP 8.0 veya Ã¼stÃ¼ gerekiyor, bulunan: ${PHP_VER}"
fi

for ext in pdo_mysql curl simplexml mbstring json openssl; do
    "$PHP_BIN" -m | grep -qi "^${ext}$" || warn "PHP eklentisi eksik gÃ¶rÃ¼nÃ¼yor: ${ext}"
done

# =====================================================================
#  2. SOURCE
# =====================================================================
step "Uygulama dosyalarÄ± alÄ±nÄ±yor / Fetching the application"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Find the directory that actually holds the application.
find_app_root() {
    local start="$1"
    if [[ -f "$start/index.php" && -f "$start/lib/bootstrap.php" ]]; then
        printf '%s' "$start"; return 0
    fi
    local candidate
    candidate="$(find "$start" -maxdepth 3 -type f -name bootstrap.php -path '*/lib/bootstrap.php' -print -quit 2>/dev/null || true)"
    [[ -n "$candidate" ]] && printf '%s' "$(dirname "$(dirname "$candidate")")" && return 0
    return 1
}

SRC_DIR=""

if [[ -z "$SOURCE" ]]; then
    # Running from a clone? Then use the files next to the script.
    if SRC_DIR="$(find_app_root "$(dirname "$SCRIPT_DIR")" 2>/dev/null)"; then
        ok "Yerel kaynak kullanÄ±lÄ±yor: $SRC_DIR"
    else
        SOURCE="https://codeload.github.com/${GITHUB_REPO}/tar.gz/refs/heads/${GITHUB_BRANCH}"
        ok "GitHub'dan indirilecek: ${GITHUB_REPO}@${GITHUB_BRANCH}"
    fi
fi

if [[ -n "$SOURCE" && -z "$SRC_DIR" ]]; then
    case "$SOURCE" in
        http://*|https://*)
            ARCHIVE="$TMP_DIR/source"
            curl -fsSL --retry 3 -o "$ARCHIVE" "$SOURCE" \
                || die "Kaynak indirilemedi: $SOURCE"
            mkdir -p "$TMP_DIR/x"
            if head -c 4 "$ARCHIVE" | grep -q 'PK'; then
                unzip -qq "$ARCHIVE" -d "$TMP_DIR/x" || die "Zip aÃ§Ä±lamadÄ±."
            else
                tar -xzf "$ARCHIVE" -C "$TMP_DIR/x" || die "ArÅŸiv aÃ§Ä±lamadÄ±."
            fi
            SRC_DIR="$(find_app_root "$TMP_DIR/x")" || die "ArÅŸiv iÃ§inde uygulama bulunamadÄ± (index.php + lib/bootstrap.php)."
            ;;
        *.zip)
            [[ -f "$SOURCE" ]] || die "Dosya yok: $SOURCE"
            mkdir -p "$TMP_DIR/x"
            unzip -qq "$SOURCE" -d "$TMP_DIR/x" || die "Zip aÃ§Ä±lamadÄ±."
            SRC_DIR="$(find_app_root "$TMP_DIR/x")" || die "Zip iÃ§inde uygulama bulunamadÄ±."
            ;;
        *)
            [[ -d "$SOURCE" ]] || die "Dizin yok: $SOURCE"
            SRC_DIR="$(find_app_root "$SOURCE")" || die "Dizinde uygulama bulunamadÄ±."
            ;;
    esac
    ok "Kaynak hazÄ±r: $SRC_DIR"
fi

# Sanity check â€” the exact failure that a partial upload causes.
for required in index.php install.php api.php lib/bootstrap.php assets/css/vaultarc.css assets/js/app.js; do
    [[ -f "$SRC_DIR/$required" ]] || die "Kaynak eksik: $required (arÅŸiv bozuk veya yanlÄ±ÅŸ klasÃ¶r)"
done
ok "Kaynak bÃ¼tÃ¼nlÃ¼ÄŸÃ¼ doÄŸrulandÄ±."

# =====================================================================
#  3. DEPLOY
# =====================================================================
step "Dosyalar yerleÅŸtiriliyor / Deploying to $INSTALL_DIR"

KEEP_CONFIG=""
if [[ -f "$INSTALL_DIR/config.php" ]]; then
    KEEP_CONFIG="$TMP_DIR/config.php"
    cp -a "$INSTALL_DIR/config.php" "$KEEP_CONFIG"
    ok "Mevcut config.php korunuyor."
fi
if [[ -d "$INSTALL_DIR/data" ]]; then
    cp -a "$INSTALL_DIR/data" "$TMP_DIR/data-backup"
    ok "Mevcut data/ klasÃ¶rÃ¼ yedeklendi."
fi

mkdir -p "$INSTALL_DIR"
rsync -a --delete \
      --exclude 'config.php' --exclude 'data/' --exclude '.git/' \
      "$SRC_DIR"/ "$INSTALL_DIR"/

[[ -n "$KEEP_CONFIG" ]] && cp -a "$KEEP_CONFIG" "$INSTALL_DIR/config.php"
if [[ -d "$TMP_DIR/data-backup" ]]; then
    rm -rf "$INSTALL_DIR/data"
    cp -a "$TMP_DIR/data-backup" "$INSTALL_DIR/data"
fi

mkdir -p "$INSTALL_DIR/data/logs" "$INSTALL_DIR/data/tmp"

WEB_USER="www-data"
chown -R "${WEB_USER}:${WEB_USER}" "$INSTALL_DIR"
find "$INSTALL_DIR" -type d -exec chmod 755 {} \;
find "$INSTALL_DIR" -type f -exec chmod 644 {} \;
chmod -R 775 "$INSTALL_DIR/data"
[[ -f "$INSTALL_DIR/config.php" ]] && chmod 640 "$INSTALL_DIR/config.php"
chmod 755 "$INSTALL_DIR/deploy/install.sh" 2>/dev/null || true
ok "Dosya izinleri ayarlandÄ±."

# =====================================================================
#  4. DATABASE
# =====================================================================
if [[ "$SKIP_DB" == "no" && "$MODE" != "update" ]]; then
    step "VeritabanÄ± hazÄ±rlanÄ±yor / Preparing the database"
    systemctl enable --now mariadb >/dev/null 2>&1 || systemctl enable --now mysql >/dev/null 2>&1 || true

    if [[ -z "$DB_PASS" ]]; then
        DB_PASS="$(openssl rand -base64 27 | tr -d '/+=' | cut -c1-24)"
    fi

    mysql --protocol=socket -uroot <<SQL
CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost';
FLUSH PRIVILEGES;
SQL
    ok "VeritabanÄ± '${DB_NAME}' ve kullanÄ±cÄ± '${DB_USER}' hazÄ±r."

    umask 077
    cat > "$CRED_FILE" <<CREDS
# ${APP_NAME} â€” kurulum bilgileri / installation details
# $(date '+%Y-%m-%d %H:%M:%S')

VeritabanÄ± sunucusu / host : localhost
Port                       : 3306
VeritabanÄ± adÄ± / name      : ${DB_NAME}
KullanÄ±cÄ± / user           : ${DB_USER}
Åifre / password           : ${DB_PASS}
Tablo Ã¶neki / prefix       : va_

Kurulum adresi / setup URL : http://SERVER-IP:${HTTP_PORT}/install.php
Uygulama dizini            : ${INSTALL_DIR}
CREDS
    chmod 600 "$CRED_FILE"
    ok "Bilgiler kaydedildi: $CRED_FILE (chmod 600)"
elif [[ "$SKIP_DB" == "yes" ]]; then
    warn "--no-db verildi, veritabanÄ± yapÄ±landÄ±rÄ±lmadÄ±."
fi

# =====================================================================
#  5. WEB SERVER
# =====================================================================
step "Web sunucusu yapÄ±landÄ±rÄ±lÄ±yor / Configuring ${WEB_SERVER}"

if [[ "$WEB_SERVER" == "nginx" ]]; then
    FPM_SOCK="/run/php/php${PHP_VER}-fpm.sock"
    [[ -S "$FPM_SOCK" ]] || FPM_SOCK="$(ls -1 /run/php/php*-fpm.sock 2>/dev/null | head -n1 || true)"
    [[ -n "$FPM_SOCK" ]] || die "php-fpm soketi bulunamadÄ±. 'systemctl status php${PHP_VER}-fpm' ile kontrol edin."
    systemctl enable --now "php${PHP_VER}-fpm" >/dev/null 2>&1 || true
    ok "PHP-FPM soketi: $FPM_SOCK"

    # Precomputed so nothing has to run inside the heredoc below (a failing
    # command substitution there would trip `set -e`).
    LISTEN_DEFAULT=""
    if [[ "$SERVER_NAME" == "_" && "$HTTP_PORT" == "80" ]]; then
        LISTEN_DEFAULT=" default_server"
    fi

    CERT_CN="$SERVER_NAME"
    if [[ "$SERVER_NAME" == "_" ]]; then
        CERT_CN="$(hostname -I 2>/dev/null | awk '{print $1}')"
        [[ -n "$CERT_CN" ]] || CERT_CN="vaultarc.local"
    fi

    SSL_BLOCK=""
    if [[ "$SELF_SIGNED" == "yes" ]]; then
        mkdir -p /etc/ssl/vaultarc
        if [[ ! -f /etc/ssl/vaultarc/vaultarc.crt ]]; then
            openssl req -x509 -nodes -newkey rsa:2048 -days 3650 \
                -keyout /etc/ssl/vaultarc/vaultarc.key \
                -out /etc/ssl/vaultarc/vaultarc.crt \
                -subj "/CN=${CERT_CN}" \
                >/dev/null 2>&1
            chmod 600 /etc/ssl/vaultarc/vaultarc.key
        fi
        SSL_BLOCK="
    listen 443 ssl;
    ssl_certificate     /etc/ssl/vaultarc/vaultarc.crt;
    ssl_certificate_key /etc/ssl/vaultarc/vaultarc.key;
    ssl_protocols TLSv1.2 TLSv1.3;"
        ok "Kendinden imzalÄ± sertifika hazÄ±r (tarayÄ±cÄ± uyarÄ± verecektir)."
    fi

    cat > /etc/nginx/sites-available/vaultarc.conf <<NGINX
# ${APP_NAME} â€” generated by deploy/install.sh
server {
    listen ${HTTP_PORT}${LISTEN_DEFAULT};${SSL_BLOCK}
    server_name ${SERVER_NAME};
    root ${INSTALL_DIR};
    index index.php;

    client_max_body_size 64M;
    charset utf-8;

    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;

    access_log /var/log/nginx/vaultarc-access.log;
    error_log  /var/log/nginx/vaultarc-error.log;

    # --- private areas -------------------------------------------------
    # The shipped .htaccess files only work on Apache, so the same rules
    # are expressed here. Exact matches win over prefix matches, which is
    # how cron/worker.php stays reachable while the rest of cron/ does not.
    location = /cron/worker.php {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:${FPM_SOCK};
        fastcgi_read_timeout 300;
    }
    location ^~ /lib/   { deny all; }
    location ^~ /cron/  { deny all; }
    location ^~ /data/  { deny all; }
    location = /config.php { deny all; }
    location = /config.sample.php { deny all; }
    location ~* \.(sql|log|md|ini|bak|old|dist|sample)\$ { deny all; }
    location ~ /\.        { deny all; }

    # --- application ---------------------------------------------------
    location / {
        try_files \$uri \$uri/ =404;
    }

    location ~ \.php\$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:${FPM_SOCK};
        fastcgi_read_timeout 300;
    }

    location ~* \.(css|js|svg|png|jpg|ico|woff2?)\$ {
        expires 7d;
        add_header Cache-Control "public";
    }
}
NGINX

    ln -sfn /etc/nginx/sites-available/vaultarc.conf /etc/nginx/sites-enabled/vaultarc.conf
    # The Ubuntu default site also claims :80 default_server.
    if [[ "$HTTP_PORT" == "80" && -e /etc/nginx/sites-enabled/default ]]; then
        rm -f /etc/nginx/sites-enabled/default
        ok "nginx varsayÄ±lan sitesi devre dÄ±ÅŸÄ± bÄ±rakÄ±ldÄ±."
    fi
    nginx -t >/dev/null 2>&1 || { nginx -t; die "nginx yapÄ±landÄ±rmasÄ± geÃ§ersiz."; }
    systemctl enable nginx >/dev/null 2>&1 || true
    systemctl reload nginx || systemctl restart nginx
    ok "nginx hazÄ±r."

else
    a2enmod rewrite headers >/dev/null 2>&1 || true
    cat > /etc/apache2/sites-available/vaultarc.conf <<APACHE
# ${APP_NAME} â€” generated by deploy/install.sh
<VirtualHost *:${HTTP_PORT}>
    ServerName ${SERVER_NAME}
    DocumentRoot ${INSTALL_DIR}

    <Directory ${INSTALL_DIR}>
        Options -Indexes +FollowSymLinks
        AllowOverride All
        Require all granted
    </Directory>

    ErrorLog  \${APACHE_LOG_DIR}/vaultarc-error.log
    CustomLog \${APACHE_LOG_DIR}/vaultarc-access.log combined
</VirtualHost>
APACHE
    if [[ "$HTTP_PORT" != "80" ]] && ! grep -q "^Listen ${HTTP_PORT}$" /etc/apache2/ports.conf; then
        echo "Listen ${HTTP_PORT}" >> /etc/apache2/ports.conf
    fi
    a2ensite vaultarc.conf >/dev/null 2>&1 || true
    [[ "$HTTP_PORT" == "80" ]] && a2dissite 000-default.conf >/dev/null 2>&1 || true
    apache2ctl configtest >/dev/null 2>&1 || { apache2ctl configtest; die "Apache yapÄ±landÄ±rmasÄ± geÃ§ersiz."; }
    systemctl enable apache2 >/dev/null 2>&1 || true
    systemctl reload apache2 || systemctl restart apache2
    ok "Apache hazÄ±r (.htaccess dosyalarÄ± etkin)."
fi

# =====================================================================
#  6. SCHEDULER
# =====================================================================
step "ZamanlayÄ±cÄ± kuruluyor / Installing the scheduler"

cat > /etc/systemd/system/vaultarc-worker.service <<UNIT
[Unit]
Description=${APP_NAME} worker tick
After=network-online.target mariadb.service
Wants=network-online.target

[Service]
Type=oneshot
User=${WEB_USER}
Group=${WEB_USER}
WorkingDirectory=${INSTALL_DIR}
ExecStart=${PHP_BIN} ${INSTALL_DIR}/cron/worker.php
# A tick is short by design; the engines resume on the next one.
TimeoutStartSec=600
Nice=10
UNIT

cat > /etc/systemd/system/vaultarc-worker.timer <<UNIT
[Unit]
Description=Run the ${APP_NAME} worker every minute

[Timer]
OnBootSec=60s
OnUnitActiveSec=60s
AccuracySec=5s
Unit=vaultarc-worker.service

[Install]
WantedBy=timers.target
UNIT

systemctl daemon-reload
systemctl enable --now vaultarc-worker.timer >/dev/null 2>&1
ok "systemd zamanlayÄ±cÄ± her dakika Ã§alÄ±ÅŸacak (vaultarc-worker.timer)."

# =====================================================================
#  7. FIREWALL
# =====================================================================
if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | head -n1 | grep -qi active; then
    step "GÃ¼venlik duvarÄ± / Firewall"
    ufw allow "${HTTP_PORT}/tcp" >/dev/null 2>&1 || true
    [[ "$SELF_SIGNED" == "yes" ]] && ufw allow 443/tcp >/dev/null 2>&1 || true
    ok "ufw: ${HTTP_PORT}/tcp aÃ§Ä±ldÄ±."
fi

# =====================================================================
#  8. SELF TEST
# =====================================================================
step "Kontrol / Self test"

IP_LOCAL="$(hostname -I 2>/dev/null | awk '{print $1}')"
[[ -n "$IP_LOCAL" ]] || IP_LOCAL="127.0.0.1"
BASE_URL="http://127.0.0.1:${HTTP_PORT}"

http_code() { curl -s -o /dev/null -w '%{http_code}' --max-time 15 "$1" || echo "000"; }

CODE_INSTALL="$(http_code "${BASE_URL}/install.php")"
CODE_CSS="$(http_code "${BASE_URL}/assets/css/vaultarc.css")"
CODE_JS="$(http_code "${BASE_URL}/assets/js/app.js")"
CODE_LIB="$(http_code "${BASE_URL}/lib/bootstrap.php")"
CODE_CFG="$(http_code "${BASE_URL}/config.php")"

[[ "$CODE_INSTALL" == "200" ]] && ok "Kurulum sayfasÄ± yanÄ±t veriyor (200)." \
                               || warn "install.php beklenmedik yanÄ±t: $CODE_INSTALL"
[[ "$CODE_CSS" == "200" ]]     && ok "Stil dosyasÄ± sunuluyor (200)." \
                               || warn "vaultarc.css yanÄ±tÄ±: $CODE_CSS â€” arayÃ¼z stilsiz gÃ¶rÃ¼nebilir."
[[ "$CODE_JS" == "200" ]]      && ok "JavaScript sunuluyor (200)." \
                               || warn "app.js yanÄ±tÄ±: $CODE_JS"
[[ "$CODE_LIB" =~ ^(403|404)$ ]] && ok "lib/ dizini web'e kapalÄ± ($CODE_LIB)." \
                                 || warn "lib/ eriÅŸilebilir gÃ¶rÃ¼nÃ¼yor ($CODE_LIB) â€” gÃ¼venlik riski!"
[[ "$CODE_CFG" =~ ^(403|404)$ ]] && ok "config.php web'e kapalÄ± ($CODE_CFG)." \
                                 || warn "config.php eriÅŸilebilir ($CODE_CFG) â€” gÃ¼venlik riski!"

systemctl is-active --quiet vaultarc-worker.timer \
    && ok "ZamanlayÄ±cÄ± Ã§alÄ±ÅŸÄ±yor." \
    || warn "ZamanlayÄ±cÄ± aktif deÄŸil: systemctl status vaultarc-worker.timer"

# =====================================================================
#  9. SUMMARY
# =====================================================================
URL_SUFFIX=""
[[ "$HTTP_PORT" != "80" ]] && URL_SUFFIX=":${HTTP_PORT}"
SETUP_HOST="$IP_LOCAL"
[[ "$SERVER_NAME" != "_" ]] && SETUP_HOST="$SERVER_NAME"

HTTPS_LINE=""
if [[ "$SELF_SIGNED" == "yes" ]]; then
    HTTPS_LINE="     ${C_BLUE}https://${SETUP_HOST}/install.php${C_RESET}  (kendinden imzalÄ± sertifika)"
fi

cat <<SUMMARY

${C_GREEN}${C_BOLD}â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•${C_RESET}
${C_GREEN}${C_BOLD}  Kurulum tamamlandÄ± / Installation complete${C_RESET}
${C_GREEN}${C_BOLD}â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•${C_RESET}

  ${C_BOLD}1) TarayÄ±cÄ±dan ÅŸu adresi aÃ§Ä±n:${C_RESET}
     ${C_BLUE}http://${SETUP_HOST}${URL_SUFFIX}/install.php${C_RESET}
${HTTPS_LINE}
  ${C_BOLD}2) SihirbazÄ±n 4. adÄ±mÄ±nda bu bilgileri girin:${C_RESET}
SUMMARY

if [[ "$SKIP_DB" == "no" && "$MODE" != "update" ]]; then
cat <<SUMMARY
     Sunucu    : localhost
     Port      : 3306
     VeritabanÄ±: ${C_BOLD}${DB_NAME}${C_RESET}
     KullanÄ±cÄ± : ${C_BOLD}${DB_USER}${C_RESET}
     Åifre     : ${C_BOLD}${DB_PASS}${C_RESET}
     Ã–nek      : va_

     (AynÄ± bilgiler: ${CRED_FILE})
SUMMARY
else
cat <<SUMMARY
     VeritabanÄ± bu betikle oluÅŸturulmadÄ± (--no-db / --update).
     Kendi MySQL bilgilerinizi girin.
SUMMARY
fi

cat <<SUMMARY

  ${C_BOLD}3) Kurulumdan sonra:${C_RESET}
     GÃ¼venlik iÃ§in sihirbaz dosyasÄ±nÄ± kaldÄ±rÄ±n:
       ${C_BLUE}rm ${INSTALL_DIR}/install.php${C_RESET}

  ${C_BOLD}FaydalÄ± komutlar${C_RESET}
     ZamanlayÄ±cÄ± durumu : systemctl status vaultarc-worker.timer
     Son tetiklemeler   : journalctl -u vaultarc-worker.service -n 50
     Elle bir tetikleme : sudo -u ${WEB_USER} ${PHP_BIN} ${INSTALL_DIR}/cron/worker.php --verbose
     Uygulama kaydÄ±     : tail -f ${INSTALL_DIR}/data/logs/worker.log
     Web sunucu kaydÄ±   : tail -f /var/log/${WEB_SERVER}/vaultarc-error.log
     GÃ¼ncelleme         : sudo bash $0 --update
     KaldÄ±rma           : sudo bash $0 --uninstall

  ${C_YELLOW}Not:${C_RESET} Bu makine yedekleme trafiÄŸini taÅŸÄ±maz; hypervisor'Ä±nÄ±za
  (vSphere 443 / Proxmox 8006) ulaÅŸabilmesi yeterlidir.

SUMMARY
