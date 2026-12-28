#!/bin/bash
# Enderchest Designer: richtet die Webseite auf einem Ubuntu- oder Debian-Server ein und hält sie aktuell.
# Kann jederzeit noch einmal gestartet werden, zum Beispiel um die Domain nachzutragen.
set -euo pipefail
QUELLE="${ECD_QUELLE:-https://raw.githubusercontent.com/Mirineralwasser/Enderchest-Designer/main/web}"
E=/etc/enderchest-designer; W=/var/www/enderchest-designer; HOL=/usr/local/sbin/enderchest-webseite; TTY="${ECD_TTY:-/dev/tty}"
sag() { printf '\n\033[1;35m%s\033[0m\n' "$*"; }
halt() { printf '\n\033[1;31m%s\033[0m\n' "$*" >&2; exit 1; }
main() {
  [ "$(id -u)" = 0 ] || halt 'Bitte mit "sudo" davor starten.'
  [ -d /usr/local/psa ] && halt 'Auf diesem Server läuft Plesk. Bitte nimm dafür den Weg mit der ZIP-Datei.'
  command -v apt-get >/dev/null || halt 'Das geht nur mit Ubuntu oder Debian. Wähle bei one.com am besten Ubuntu 24.04.'
  local key="${1:-}"; [ -z "$key" ] && [ -f $E/schluessel ] && key=$(cat $E/schluessel)
  [[ "$key" =~ ^[0-9a-f]{64}$ ]] || halt 'Der Schlüssel am Ende des Befehls fehlt oder ist nicht vollständig. Bitte kopiere den ganzen Befehl.'
  if ! command -v nginx >/dev/null && ss -ltnH 'sport = :80' 2>/dev/null | grep -q .; then halt 'Auf diesem Server läuft schon eine andere Webseite. Ich ändere nichts.'; fi
  umask 077; mkdir -p $E; printf '%s' "$key" > $E/schluessel; umask 022; mkdir -p $W

  sag 'Ein paar Angaben für Impressum und Datenschutz. Sie bleiben auf diesem Server und stehen später öffentlich auf der Seite.'
  echo 'Du kannst eine Zeile mit Enter leer lassen und später nachtragen.'
  frage name 'Vor- und Nachname'; frage strasse 'Straße und Hausnummer'; frage ort 'PLZ und Ort'; frage mail 'E-Mail-Adresse'
  sag 'Deine Domain, zum Beispiel meine-seite.de. Noch keine? Dann einfach Enter.'
  frage domain 'Domain'
  local dom; dom=$(sed -E 's#^https?://##; s#/.*$##; s#^www\.##; s# ##g' $E/domain | tr 'A-Z' 'a-z'); [[ -z "$dom" || "$dom" =~ ^([a-z0-9-]+\.)+[a-z]{2,}$ ]] || halt "\"$dom\" sieht nicht wie eine Domain aus."
  printf '%s' "$dom" > $E/domain
  touch $E/{chef,hugoauth_id,hugoauth_secret,hugoauth_key,hugo_nachweis,modus}; chmod 600 $E/*
  if [ -n "$dom" ]; then
    sag 'Anmeldung mit HugoAuth. Dafür musst du deine Seite unter www.hugosmp.net/account/sites/ angelegt haben.'
    local h; read -rp 'Jetzt einrichten oder ändern? [j/n] ' h < "$TTY" || true
    if [[ "$h" =~ ^[jJyY] ]]; then
      echo 'Mit Enter bleibt, was schon gespeichert ist. Diese Werte nie weitergeben, auch nicht an eine KI.'
      frage hugo_nachweis 'Nachweis-Wert für hugosmp.txt'; frage hugoauth_id 'Client-ID'; geheim hugoauth_secret 'Client-Secret (hsmp_secret_…)'; geheim hugoauth_key 'API-Schlüssel zum Lesen (hsmp_…)'
      frage chef 'Dein Minecraft-Name, damit du fremde Designs löschen kannst'
      read -rp 'Hat HugoSMP deine Seite schon freigeschaltet? [j/n] ' h < "$TTY" || true; if [[ "$h" =~ ^[jJyY] ]]; then printf live > $E/modus; else printf test > $E/modus; fi
    fi
  fi
  tr -cd 'A-Za-z0-9_.=:-' < $E/hugo_nachweis > $W/hugosmp.txt; chmod 644 $W/hugosmp.txt

  sag 'Webserver wird installiert. Das dauert ein bis zwei Minuten.'
  export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
  apt-get update -qq; apt-get install -y -qq nginx curl openssl ca-certificates unattended-upgrades certbot python3-certbot-nginx python3 python3-cryptography >/dev/null
  printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' > /etc/apt/apt.conf.d/20auto-upgrades

  holer; $HOL || halt 'Die Webseite konnte nicht geladen werden. Bitte versuche es in ein paar Minuten noch einmal.'
  regeln; dienst; [ "$(cat $E/nginx-domain 2>/dev/null)" = "2 $dom" ] || { seite "$dom"; printf '2 %s' "$dom" > $E/nginx-domain; }
  rm -f /etc/nginx/sites-enabled/default; nginx -t -q; systemctl enable -q nginx; systemctl restart nginx
  if command -v ufw >/dev/null && ufw status | grep -q '^Status: active'; then ufw allow 80/tcp >/dev/null; ufw allow 443/tcp >/dev/null; fi
  systemctl daemon-reload; systemctl enable -q --now enderchest-webseite.timer; systemctl enable -q enderchest-dienst; systemctl restart enderchest-dienst

  local ip; ip=$(curl -4 -fsS --max-time 8 https://api.ipify.org 2>/dev/null || hostname -I | awk '{print $1}')
  if [ -z "$dom" ]; then sag "Fertig! Zum Ansehen: http://$ip"; echo 'Das ist erst die Testadresse ohne Verschlüsselung. Sobald du eine Domain hast, starte denselben Befehl noch einmal.'; return; fi
  zeigt() { getent ahostsv4 "$1" | awk '{print $1}' | grep -qxF "$ip"; }
  if ! zeigt "$dom"; then sag "Die Seite läuft, aber $dom zeigt noch nicht auf diesen Server."; echo "Trage bei der Domain in den DNS-Einstellungen einen A-Eintrag mit $ip ein (Hostname leer lassen, dazu einen mit www)."; echo "Warte etwas und starte denselben Befehl noch einmal. Bis dahin: http://$ip"; return; fi
  local d=(-d "$dom"); if zeigt "www.$dom"; then d+=(-d "www.$dom"); fi
  sag 'Verschlüsselung (https) wird eingerichtet, kostenlos über Let’s Encrypt.'
  local ja; read -rp 'Einverstanden mit den Nutzungsbedingungen von Let’s Encrypt (letsencrypt.org/repository)? [j/n] ' ja < "$TTY"; [[ "$ja" =~ ^[jJyY] ]] || { echo "Ohne Zustimmung bleibt die Seite unverschlüsselt: http://$dom"; return; }
  if certbot --nginx -n --agree-tos --register-unsafely-without-email --keep-until-expiring --redirect "${d[@]}" >/var/log/enderchest-https.log 2>&1; then systemctl reload nginx; sag "Fertig! Deine Webseite: https://$dom"; [ -s $E/hugoauth_id ] && echo "Rückkehr-Adresse für HugoAuth (genau so eintragen): https://$dom/api/zurueck"; else sag "Die Seite läuft unter http://$dom, aber https hat nicht geklappt."; echo 'Warte 10 Minuten und starte denselben Befehl noch einmal.'; tail -n 5 /var/log/enderchest-https.log; fi
}
geheim() { local neu='' alt=''; [ -s "$E/$1" ] && alt=' [gespeichert]'; read -rsp "$2$alt: " neu < "$TTY" || true; echo; [ -z "$neu" ] || printf '%s' "$neu" | tr -cd 'A-Za-z0-9_.-' > "$E/$1"; }
frage() { local alt='' neu=''; [ -f "$E/$1" ] && alt=$(cat "$E/$1"); read -rp "$2${alt:+ [$alt]}: " neu < "$TTY" || true; [ -n "$neu" ] || neu="$alt"; printf '%s' "$neu" > "$E/$1"; }
# Holt neue Fassungen der Webseite. Das Paket ist verschlüsselt und wird vor dem Auspacken geprüft
holer() {
  cat > $HOL <<HOLER
#!/bin/bash
set -euo pipefail
exec 9>/run/enderchest-webseite.lock; flock -n 9 || exit 0
E=$E; W=$W; Q=$QUELLE
HOLER
  cat >> $HOL <<'HOLER'
K=$(cat $E/schluessel); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
H=$(printf 'pruefen%s' "$K" | sha256sum | cut -c1-64); printf 'packen%s' "$K" | sha256sum | cut -c1-64 > "$T/k"
curl -fsS --retry 3 --max-time 60 -H 'Cache-Control: no-cache' "$Q/stand.txt" -o "$T/stand"
read -r NR GROSS KLEIN SIEGEL < "$T/stand"
[[ "$NR" =~ ^[0-9]{1,9}$ && "$GROSS" =~ ^[0-9a-f]{64}$ && "$KLEIN" =~ ^[0-9a-f]{64}$ ]] || { echo 'Stand unlesbar'; exit 1; }
[ "$(printf '%s %s %s' "$NR" "$GROSS" "$KLEIN" | openssl dgst -sha256 -mac HMAC -macopt "hexkey:$H" | awk '{print $NF}')" = "$SIEGEL" ] || { echo 'Siegel stimmt nicht'; exit 1; }
ALT=$(cat $W/nr 2>/dev/null || echo 0); WER=$(cat $E/{name,strasse,ort,mail} 2>/dev/null | sha256sum | cut -c1-64)
[ "$NR" -lt "$ALT" ] && exit 0
[ "$NR" = "$ALT" ] && [ "$WER" = "$(cat $W/wer 2>/dev/null || true)" ] && [ -e $W/aktuell/index.html ] && exit 0
mkdir -p $W/pakete "$T/neu"
for h in $GROSS $KLEIN; do
  if ! echo "$h  $W/pakete/$h" | sha256sum -c --status 2>/dev/null; then curl -fsS --retry 3 --max-time 300 "$Q/$h.bin" -o "$T/p"; echo "$h  $T/p" | sha256sum -c --status || { echo 'Paket beschädigt'; exit 1; }; mv "$T/p" "$W/pakete/$h"; fi
  openssl enc -d -aes-256-cbc -pbkdf2 -pass "file:$T/k" -in "$W/pakete/$h" | tar -xzf - -C "$T/neu" --no-same-owner
done
export ECD_E=$E; perl -CSDA -0pi -e 'BEGIN{%t=(name=>"Vor- und Nachname",strasse=>"Stra\x{df}e und Hausnummer",ort=>"PLZ und Ort",mail=>"E-Mail-Adresse");for $k(keys %t){my $v="";if(open my $f,"<:utf8","$ENV{ECD_E}/$k"){local $/;$v=<$f>//""}$v=~s/^\s+|\s+$//g;$v=~s/&/&amp;/g;$v=~s/</&lt;/g;$v=~s/>/&gt;/g;$w{$k}=$v ne ""?$v:"<mark>$t{$k} fehlt noch</mark>"}} s/\@\@(name|strasse|ort|mail)\@\@/$w{$1}/g' "$T/neu/impressum.html" "$T/neu/datenschutz.html"
Z=$W/stand-$NR-$(date +%s); mv "$T/neu" "$Z"; chmod -R a+rX,go-w "$Z"; ln -sfn "$Z" $W/neu; mv -T $W/neu $W/aktuell
echo "$NR" > $W/nr; echo "$WER" > $W/wer; for d in $W/stand-*; do [ "$d" = "$Z" ] || rm -rf "$d"; done; for f in $W/pakete/*; do case "$f" in */$GROSS|*/$KLEIN) ;; *) rm -f "$f" ;; esac; done
[ -f /etc/systemd/system/enderchest-dienst.service ] && systemctl try-restart enderchest-dienst || true
echo "Webseite ist auf Stand $NR"
HOLER
  chmod 755 $HOL
  printf '[Unit]\nDescription=Enderchest Designer Webseite aktualisieren\nAfter=network-online.target\n[Service]\nType=oneshot\nExecStart=%s\n' $HOL > /etc/systemd/system/enderchest-webseite.service
  printf '[Unit]\nDescription=Enderchest Designer Webseite aktualisieren\n[Timer]\nOnBootSec=2min\nOnUnitActiveSec=20min\nRandomizedDelaySec=120\n[Install]\nWantedBy=timers.target\n' > /etc/systemd/system/enderchest-webseite.timer
}
dienst() {
  cat > /etc/systemd/system/enderchest-dienst.service <<UNIT
[Unit]
Description=Enderchest Designer: Anmeldung und Community
After=network-online.target
Wants=network-online.target
[Service]
ExecStart=/usr/bin/python3 -I $W/aktuell/.dienst/dienst.py
Restart=always
RestartSec=5
DynamicUser=yes
StateDirectory=enderchest-designer
StateDirectoryMode=0700
$(for f in domain chef modus hugoauth_id hugoauth_secret hugoauth_key; do echo "LoadCredential=$f:$E/$f"; done)
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectControlGroups=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
CapabilityBoundingSet=
MemoryMax=600M
[Install]
WantedBy=multi-user.target
UNIT
}
regeln() {
  cat > /etc/nginx/snippets/enderchest-designer.conf <<NGINX
root $W/aktuell; index index.html; server_tokens off;
access_log off; error_log /var/log/nginx/error.log crit;
gzip on; gzip_min_length 1000; gzip_types text/css text/javascript application/javascript application/json application/manifest+json;
$(d=$(cat $E/domain); [ -z "$d" ] || echo "if (\$host = www.$d) { return 301 \$scheme://$d\$request_uri; }")
add_header Content-Security-Policy "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline' https://www.hugosmp.net; img-src 'self' data: blob: https://www.hugosmp.net; font-src 'self' https://www.hugosmp.net; connect-src 'self' data: blob:; worker-src 'self' blob:; manifest-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'" always;
add_header X-Content-Type-Options nosniff always;
add_header Referrer-Policy no-referrer always;
add_header Cache-Control no-cache;
error_page 404 /404.html;
location / { try_files \$uri \$uri/ \$uri.html =404; }
location ^~ /app { return 301 /; }
location ^~ /api/ { proxy_pass http://127.0.0.1:8130; proxy_http_version 1.1; proxy_set_header Connection ""; proxy_set_header Host \$host; proxy_set_header X-Real-IP \$remote_addr; client_max_body_size 64k; }
location = /.well-known/hugosmp.txt { default_type text/plain; alias $W/hugosmp.txt; }
location ~ /\. { return 404; }
location ~ \.webmanifest\$ { types { } default_type application/manifest+json; }
NGINX
}
seite() {
  local namen='_'; [ -n "$1" ] && namen="$1 www.$1"
  local v6=''; [ -s /proc/net/if_inet6 ] && v6='listen [::]:80 default_server;'
  cat > /etc/nginx/sites-available/enderchest-designer <<NGINX
server {
  listen 80 default_server; $v6
  server_name $namen;
  include snippets/enderchest-designer.conf;
}
NGINX
  ln -sfn /etc/nginx/sites-available/enderchest-designer /etc/nginx/sites-enabled/enderchest-designer
}
main "$@"
