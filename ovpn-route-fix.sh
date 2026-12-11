#!/bin/bash
# Apaga a rota de bypass do OpenVPN Connect para o servidor da VPN quando ela
# aponta para o gateway de uma rede anterior.
#
# Por quê: ao trocar de rede, o ovpnagent (OpenVPN Connect 3.8.1 no macOS)
# recria essa rota com o gateway antigo e não a corrige depois, e a VPN não
# conecta mais. Se o par gateway+interface da rota não é nenhum default atual,
# a rota está velha. Sem ela, o agente a recria certa na próxima conexão.
#
# Configuração (variáveis de ambiente; o install.sh grava no LaunchDaemon):
#   VPN_HOST       host do servidor da VPN, resolvido a cada execução
#   VPN_SERVER_IP  IP do servidor, conferido junto com os IPs do DNS

set -u

VPN_HOST="${VPN_HOST:-}"
VPN_SERVER_IP="${VPN_SERVER_IP:-}"

if [ -z "$VPN_HOST" ] && [ -z "$VPN_SERVER_IP" ]; then
  logger -t ovpn-route-fix "configure VPN_HOST ou VPN_SERVER_IP"
  echo "configure VPN_HOST ou VPN_SERVER_IP" >&2
  exit 1
fi

# Todos os registros A: com round-robin o OpenVPN pode ter conectado em qualquer um.
ips="$VPN_SERVER_IP"
if [ -n "$VPN_HOST" ]; then
  ips="$ips $(dig +short +time=2 +tries=1 "$VPN_HOST" A 2>/dev/null | grep -E '^[0-9]+(\.[0-9]+){3}$' | tr '\n' ' ')"
fi
[ -n "${ips// /}" ] || exit 0

routes=$(netstat -rn -f inet)

defaults=$(awk '$1 == "default" { printf "%s@%s ", $2, $4 }' <<<"$routes")
# Sem gateway default a rede ainda está subindo; a próxima execução decide.
[ -n "$defaults" ] || exit 0

# Só rotas estáticas por gateway IPv4 fora do túnel: ignora ARP da LAN e rotas via utun.
stale=$(awk -v ips="$ips" -v defs="$defaults" '
  BEGIN {
    n = split(ips, a, " "); for (i = 1; i <= n; i++) want[a[i]] = 1
    n = split(defs, d, " "); for (i = 1; i <= n; i++) ok[d[i]] = 1
  }
  {
    dest = $1; sub(/\/32$/, "", dest)
    if (!(dest in want) || $3 !~ /G/ || $3 !~ /S/ || $4 ~ /^utun/) next
    if ($2 !~ /^[0-9]+(\.[0-9]+){3}$/ || (($2 "@" $4) in ok)) next
    print $1, $2, $3, $4
  }' <<<"$routes")
[ -n "$stale" ] || exit 0

status=0
while read -r dest gw flags netif; do
  ip="${dest%/32}"
  # Apaga na forma em que a rota existe: o OpenVPN cria como net /32.
  if [ "$dest" != "$ip" ]; then
    target=(-net "$ip" -netmask 255.255.255.255 "$gw")
  else
    target=(-host "$ip" "$gw")
  fi
  scope=()
  [[ "$flags" == *I* ]] && scope=(-ifscope "$netif")

  if route -n delete "${scope[@]+"${scope[@]}"}" "${target[@]}" >/dev/null 2>&1; then
    logger -t ovpn-route-fix "apagou rota velha para $ip via $gw ($netif); defaults atuais: $defaults"
  else
    logger -t ovpn-route-fix "falhou ao apagar rota velha para $ip via $gw ($netif)"
    status=1
  fi
done <<<"$stale"

exit "$status"
