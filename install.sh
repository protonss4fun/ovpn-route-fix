#!/bin/bash
# Instala o LaunchDaemon que apaga a rota velha da VPN, ou o remove.
#
#   sudo ./install.sh <host-da-vpn>
#   sudo ./install.sh --uninstall
set -euo pipefail

LABEL="local.ovpn-route-fix"
# Diretório só de root: o daemon roda este script como root a cada 30 s, então
# quem pudesse escrever no diretório viraria root (ex.: /usr/local/bin do Homebrew).
BIN_DIR="/Library/PrivilegedHelperTools"
BIN="$BIN_DIR/ovpn-route-fix.sh"
PLIST="/Library/LaunchDaemons/$LABEL.plist"
HERE="$(cd "$(dirname "$0")" && pwd)"

usage() {
  echo "uso: sudo $0 <host-da-vpn> | --uninstall" >&2
  exit 2
}

[ $# -eq 1 ] || usage
arg="$1"

# O host vai para o plist e para o dig: aceita só nome DNS ou IPv4.
if [ "$arg" != "--uninstall" ] && ! [[ "$arg" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]]; then
  echo "host inválido: $arg" >&2
  exit 2
fi

if [ "$(id -u)" -ne 0 ]; then
  echo "rode com sudo" >&2
  exit 1
fi

unload() {
  launchctl bootout "system/$LABEL" 2>/dev/null || true
  # bootout é assíncrono: espera o serviço sair antes de seguir.
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    launchctl print "system/$LABEL" >/dev/null 2>&1 || return 0
    sleep 0.5
  done
}

if [ "$arg" = "--uninstall" ]; then
  unload
  rm -f "$PLIST" "$BIN"
  echo "Removido."
  exit 0
fi

ip=$(dig +short +time=3 +tries=2 "$arg" A | grep -E '^[0-9]+(\.[0-9]+){3}$' | tail -1 || true)
[ -n "$ip" ] || { echo "não consegui resolver $arg; conecte a uma rede e tente de novo" >&2; exit 1; }

# Monta o plist antes de descarregar o serviço atual, para uma falha aqui não deixá-lo parado.
tmp_plist=$(mktemp)
trap 'rm -f "$tmp_plist"' EXIT
cp "$HERE/$LABEL.plist" "$tmp_plist"
plutil -insert EnvironmentVariables -json "{\"VPN_HOST\":\"$arg\",\"VPN_SERVER_IP\":\"$ip\"}" "$tmp_plist"
plutil -lint "$tmp_plist" >/dev/null

install -d -o root -g wheel -m 755 "$BIN_DIR"
unload
install -o root -g wheel -m 755 "$HERE/ovpn-route-fix.sh" "$BIN"
install -o root -g wheel -m 644 "$tmp_plist" "$PLIST"

if ! launchctl bootstrap system "$PLIST"; then
  echo "o serviço não carregou; rode de novo: sudo launchctl bootstrap system $PLIST" >&2
  exit 1
fi

echo "Instalado para $arg ($ip)."
