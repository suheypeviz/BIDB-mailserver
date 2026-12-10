#!/bin/bash
set -euo pipefail

# ==============================================================================
# RSPAMD WEB ARAYUZU (HISTORY DROPDOWN & ACTION ROZETLERI) TURKCELESTIRME BETIGI
# Hedef dizin : /usr/share/rspamd/www/js/app
# Yedek dizini: /home/suheyp/rspamd_ui_backup/<zaman_damgasi>/app
# ==============================================================================

if [ "$EUID" -ne 0 ]; then
  echo "Lutfen bu betigi root veya sudo ile calistirin: sudo bash $0"
  exit 1
fi

WWW_APP_DIR="/usr/share/rspamd/www/js/app"
BACKUP_ROOT="/home/suheyp/rspamd_ui_backup"
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
BACKUP_DIR="${BACKUP_ROOT}/${TIMESTAMP}"

if [ ! -d "$WWW_APP_DIR" ]; then
  echo "Hata: $WWW_APP_DIR dizini bulunamadi."
  exit 1
fi

echo "[1/3] Yedek aliniyor -> ${BACKUP_DIR}/app"
mkdir -p "${BACKUP_DIR}"
cp -r "${WWW_APP_DIR}" "${BACKUP_DIR}/app"

if id "suheyp" &>/dev/null; then
  chown -R suheyp:suheyp "${BACKUP_ROOT}"
fi

echo "[2/3] Action rozetleri ve History dropdown etiketleri guncelleniyor..."
python3 - << 'PYEOF'
import glob
import re

app_dir = "/usr/share/rspamd/www/js/app"
rspamd_path = f"{app_dir}/rspamd.js"

with open(rspamd_path, "r", encoding="utf-8") as f:
    content = f.read()

# Onceki denemelerden kalmis yan yana/ic ice action_map / actionTrMap / action_tr_map / action_label
# bloklarini ve badge kosullarini tek bir temiz blokla degistir.
lines = content.splitlines(keepends=True)

if_idx = None
for i, line in enumerate(lines):
    if 'if (item.action ===' in line and 'no action' in line:
        if_idx = i
        break

if if_idx is None:
    raise RuntimeError("rspamd.js icinde 'if (item.action ===' satiri bulunamadi.")

# if satirinin hemen ustundeki harita tanimlarini (action_map, actionTrMap, action_tr_map, action_label) bul
start_idx = if_idx
k = if_idx - 1
while k >= 0:
    s = lines[k].strip()
    if (
        s == ""
        or s.startswith("var action_map")
        or s.startswith("var actionTrMap")
        or s.startswith("var action_tr_map")
        or s.startswith("var action_label")
        or re.match(r'^["\'][^"\']+["\']\s*:\s*["\'][^"\']*["\'],?$', s)
        or s == "};"
    ):
        start_idx = k
        k -= 1
    else:
        break

# if (...) { ... } else { ... } blogunun kapanis satirini bul
end_idx = None
brace_depth = 0
started_braces = False
for j in range(if_idx, len(lines)):
    for ch in lines[j]:
        if ch == "{":
            brace_depth += 1
            started_braces = True
        elif ch == "}":
            brace_depth -= 1
    if started_braces and brace_depth == 0:
        end_idx = j
        break

if end_idx is None:
    raise RuntimeError("rspamd.js icinde 'if (item.action ===' blogunun kapanisi bulunamadi.")

orig_if_line = lines[if_idx]
indent = orig_if_line[:len(orig_if_line) - len(orig_if_line.lstrip(" \t"))]
unit = "\t" if "\t" in indent else "    "
inner = indent + unit

clean_block = (
    f"{indent}var action_tr_map = {{\n"
    f"{inner}\"clean\": \"Temiz\",\n"
    f"{inner}\"no action\": \"İşlem yok\",\n"
    f"{inner}\"rewrite subject\": \"Konuyu değiştir\",\n"
    f"{inner}\"add header\": \"Başlık ekle\",\n"
    f"{inner}\"probable spam\": \"Olası spam\",\n"
    f"{inner}\"spam\": \"Spam\",\n"
    f"{inner}\"reject\": \"Reddedildi\",\n"
    f"{inner}\"soft reject\": \"Geçici red\",\n"
    f"{inner}\"greylist\": \"Gri liste\"\n"
    f"{indent}}};\n"
    f"{indent}var action_label = action_tr_map[item.action] || item.action;\n"
    f"{indent}if (item.action === \"clean\" || item.action === \"no action\") {{\n"
    f"{inner}item.action = \"<div style=\x27font-size:11px\x27 class=\x27badge badge-success\x27>\" + action_label + \"</div>\";\n"
    f"{indent}}} else if (item.action === \"rewrite subject\" || item.action === \"add header\" || item.action === \"probable spam\") {{\n"
    f"{inner}item.action = \"<div style=\x27font-size:11px\x27 class=\x27badge badge-warning\x27>\" + action_label + \"</div>\";\n"
    f"{indent}}} else if (item.action === \"spam\" || item.action === \"reject\") {{\n"
    f"{inner}item.action = \"<div style=\x27font-size:11px\x27 class=\x27badge badge-danger\x27>\" + action_label + \"</div>\";\n"
    f"{indent}}} else {{\n"
    f"{inner}item.action = \"<div style=\x27font-size:11px\x27 class=\x27badge badge-info\x27>\" + action_label + \"</div>\";\n"
    f"{indent}}}\n"
)

lines[start_idx:end_idx + 1] = [clean_block]
updated_rspamd = "".join(lines)

# Olasilikla baska bir yerde kalmis '+ item.action +' rozet ifadelerini de guvenli sekilde degistir
updated_rspamd = re.sub(
    r'(class=[\x27"]badge badge-[^\x27"]*[\x27"]>)\s*\+\s*item\.action\s*\+\s*(</div>)',
    r'\1" + (action_tr_map[item.action] || item.action) + "\2',
    updated_rspamd,
)

with open(rspamd_path, "w", encoding="utf-8") as f:
    f.write(updated_rspamd)

# Dropdown / dizi ([...]) icindeki aksiyon etiketlerini Turkcelestir
label_map = {
    "no action": "İşlem yok",
    "greylist": "Gri liste",
    "add header": "Başlık ekle",
    "rewrite subject": "Konuyu değiştir",
    "soft reject": "Geçici red",
    "reject": "Reddedildi",
}

for path in sorted(glob.glob(f"{app_dir}/*.js")):
    with open(path, "r", encoding="utf-8") as f:
        text = f.read()

    orig = text
    for eng, tr in label_map.items():
        text = re.sub(
            rf"([\[,]\s*[\"'\'']){re.escape(eng)}([\"'\''])",
            rf"\g<1>{tr}\g<2>",
            text,
        )

    if text != orig:
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
        print("JS guncellendi:", path)
PYEOF

python3 -c '
path = "/usr/share/rspamd/www/js/app/rspamd.js"
with open(path, "r", encoding="utf-8") as f:
    text = f.read()

# Harita icindeki bozulmus anahtarlari (sol taraflari) dogru ingilizce anahtarlara cevir
key_fixes = [
    ("\"İşlem yok\": \"İşlem yok\"", "\"no action\": \"İşlem yok\""),
    ("\"Konuyu değiştir\": \"Konuyu değiştir\"", "\"rewrite subject\": \"Konuyu değiştir\""),
    ("\"Başlık ekle\": \"Başlık ekle\"", "\"add header\": \"Başlık ekle\""),
    ("\"Reddedildi\": \"Reddedildi\"", "\"reject\": \"Reddedildi\""),
    ("\"Geçici red\": \"Geçici red\"", "\"soft reject\": \"Geçici red\""),
    ("\"Gri liste\": \"Gri liste\"", "\"greylist\": \"Gri liste\""),
]

for old_k, new_k in key_fixes:
    text = text.replace(old_k, new_k)

with open(path, "w", encoding="utf-8") as f:
    f.write(text)
'

echo "[3/3] Dogrulama yapiliyor..."
grep -rnE "action_tr_map|İşlem yok|Gri liste|Başlık ekle|Konuyu değiştir|Geçici red|Reddedildi" "${WWW_APP_DIR}/" | head -n 25

echo "=================================================================="
echo " Tamamlandi!"
echo " Yedek konumu : ${BACKUP_DIR}/app"
echo " Geri yukleme : sudo cp -r ${BACKUP_DIR}/app/* ${WWW_APP_DIR}/"
echo " Tarayicida   : Ctrl + Shift + R ile onbelleksiz yenileyin."
echo "=================================================================="
