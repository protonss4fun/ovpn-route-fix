#!/usr/bin/env bats
# Testes do ovpn-route-fix.sh com netstat, route, dig e logger falsos no PATH,
# e da validação de argumentos do install.sh (sem root, não instala nada).

SCRIPT="$BATS_TEST_DIRNAME/ovpn-route-fix.sh"
INSTALL="$BATS_TEST_DIRNAME/install.sh"
NET_DELETE="-n delete -net 203.0.113.10 -netmask 255.255.255.255 172.23.88.1"

setup() {
  STUBS="$BATS_TEST_TMPDIR/stubs"
  mkdir -p "$STUBS"
  export ROUTE_CALLS="$BATS_TEST_TMPDIR/route_calls"
  export FAKE_NETSTAT="$BATS_TEST_TMPDIR/netstat_out"
  export FAKE_DIG="$BATS_TEST_TMPDIR/dig_out"
  : >"$ROUTE_CALLS"
  : >"$FAKE_DIG"

  printf '#!/bin/bash\ncat "$FAKE_NETSTAT"\n' >"$STUBS/netstat"
  printf '#!/bin/bash\necho "$*" >>"$ROUTE_CALLS"\nexit "${ROUTE_EXIT:-0}"\n' >"$STUBS/route"
  printf '#!/bin/bash\ncat "$FAKE_DIG"\n' >"$STUBS/dig"
  printf '#!/bin/bash\nexit 0\n' >"$STUBS/logger"
  chmod +x "$STUBS"/*
  export PATH="$STUBS:/usr/bin:/bin"
  export VPN_HOST="vpn.example.com"
  unset VPN_SERVER_IP ROUTE_EXIT
}

routes() {
  {
    echo "Routing tables"
    echo
    echo "Internet:"
    echo "Destination        Gateway            Flags               Netif Expire"
    cat
  } >"$FAKE_NETSTAT"
}

@test "apaga a rota quando o gateway dela é de outra rede" {
  echo "203.0.113.10" >"$FAKE_DIG"
  routes <<'EOF'
default            192.168.1.1        UGScg                 en5
203.0.113.10/32    172.23.88.1        UGSc                  en0
EOF
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(cat "$ROUTE_CALLS")" = "$NET_DELETE" ]
}

@test "mantém a rota quando gateway e interface são de um default atual" {
  echo "203.0.113.10" >"$FAKE_DIG"
  routes <<'EOF'
default            192.168.1.1        UGScg                 en0
203.0.113.10/32    192.168.1.1        UGSc                  en0
EOF
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ ! -s "$ROUTE_CALLS" ]
}

@test "mantém a rota quando ela bate com qualquer um dos defaults" {
  echo "203.0.113.10" >"$FAKE_DIG"
  routes <<'EOF'
default            10.0.0.1           UGScg                 en5
default            192.168.1.1        UGScIg                en0
203.0.113.10/32    192.168.1.1        UGSc                  en0
EOF
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ ! -s "$ROUTE_CALLS" ]
}

@test "apaga quando o gateway é o mesmo mas a interface mudou" {
  echo "203.0.113.10" >"$FAKE_DIG"
  routes <<'EOF'
default            192.168.1.1        UGScg                 en0
203.0.113.10/32    192.168.1.1        UGSc                  en5
EOF
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(cat "$ROUTE_CALLS")" = "-n delete -net 203.0.113.10 -netmask 255.255.255.255 192.168.1.1" ]
}

@test "apaga só a duplicata velha, com -ifscope quando ela tem escopo" {
  echo "203.0.113.10" >"$FAKE_DIG"
  routes <<'EOF'
default            192.168.1.1        UGScg                 en5
203.0.113.10/32    192.168.1.1        UGSc                  en5
203.0.113.10/32    172.23.88.1        UGScI                 en0
EOF
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(cat "$ROUTE_CALLS")" = "-n delete -ifscope en0 -net 203.0.113.10 -netmask 255.255.255.255 172.23.88.1" ]
}

@test "apaga rota host na forma -host" {
  echo "203.0.113.10" >"$FAKE_DIG"
  routes <<'EOF'
default            192.168.1.1        UGScg                 en0
203.0.113.10       172.23.88.1        UGHS                  en0
EOF
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(cat "$ROUTE_CALLS")" = "-n delete -host 203.0.113.10 172.23.88.1" ]
}

@test "ignora entrada ARP do servidor na LAN" {
  echo "192.168.1.50" >"$FAKE_DIG"
  routes <<'EOF'
default            192.168.1.1        UGScg                 en0
192.168.1.50       9c:69:d3:11:45:d6  UHLWI                 en0
EOF
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ ! -s "$ROUTE_CALLS" ]
}

@test "ignora rota para o servidor via túnel" {
  echo "203.0.113.10" >"$FAKE_DIG"
  routes <<'EOF'
default            192.168.1.1        UGScg                 en0
203.0.113.10/32    10.8.0.1           UGSc                  utun4
EOF
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ ! -s "$ROUTE_CALLS" ]
}

@test "não faz nada sem rota para o servidor" {
  echo "203.0.113.10" >"$FAKE_DIG"
  routes <<'EOF'
default            192.168.1.1        UGScg                 en0
203.0.113.100/32   172.23.88.1        UGSc                  en0
EOF
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ ! -s "$ROUTE_CALLS" ]
}

@test "não faz nada sem gateway default (rede subindo)" {
  echo "203.0.113.10" >"$FAKE_DIG"
  routes <<'EOF'
203.0.113.10/32    172.23.88.1        UGSc                  en0
EOF
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ ! -s "$ROUTE_CALLS" ]
}

@test "confere todos os registros A do DNS" {
  printf 'vpn-lb.example.com.\n203.0.113.10\n198.51.100.20\n' >"$FAKE_DIG"
  routes <<'EOF'
default            192.168.1.1        UGScg                 en0
203.0.113.10/32    172.23.88.1        UGSc                  en0
EOF
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(cat "$ROUTE_CALLS")" = "$NET_DELETE" ]
}

@test "confere VPN_SERVER_IP mesmo quando o DNS responde outro IP" {
  echo "198.51.100.20" >"$FAKE_DIG"
  export VPN_SERVER_IP="203.0.113.10"
  routes <<'EOF'
default            192.168.1.1        UGScg                 en0
203.0.113.10/32    172.23.88.1        UGSc                  en0
EOF
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(cat "$ROUTE_CALLS")" = "$NET_DELETE" ]
}

@test "não faz nada quando o DNS não responde e não há VPN_SERVER_IP" {
  routes <<'EOF'
default            192.168.1.1        UGScg                 en0
203.0.113.10/32    172.23.88.1        UGSc                  en0
EOF
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ ! -s "$ROUTE_CALLS" ]
}

@test "funciona só com VPN_SERVER_IP, sem VPN_HOST" {
  unset VPN_HOST
  export VPN_SERVER_IP="203.0.113.10"
  routes <<'EOF'
default            192.168.1.1        UGScg                 en0
203.0.113.10/32    172.23.88.1        UGSc                  en0
EOF
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(cat "$ROUTE_CALLS")" = "$NET_DELETE" ]
}

@test "sai com 1 quando o route falha" {
  echo "203.0.113.10" >"$FAKE_DIG"
  export ROUTE_EXIT=1
  routes <<'EOF'
default            192.168.1.1        UGScg                 en0
203.0.113.10/32    172.23.88.1        UGSc                  en0
EOF
  run "$SCRIPT"
  [ "$status" -eq 1 ]
  [ "$(cat "$ROUTE_CALLS")" = "$NET_DELETE" ]
}

@test "falha sem VPN_HOST nem VPN_SERVER_IP" {
  unset VPN_HOST
  routes <<'EOF'
default            192.168.1.1        UGScg                 en0
EOF
  run "$SCRIPT"
  [ "$status" -eq 1 ]
  [ ! -s "$ROUTE_CALLS" ]
}

@test "install.sh sem argumento mostra o uso" {
  run "$INSTALL"
  [ "$status" -eq 2 ]
  [[ "$output" == *"uso:"* ]]
}

@test "install.sh recusa host com caracteres de injeção" {
  run "$INSTALL" 'vpn.example.com","X":"y'
  [ "$status" -eq 2 ]
  [[ "$output" == *"host inválido"* ]]
  run "$INSTALL" '-oProxy=x'
  [ "$status" -eq 2 ]
}

@test "install.sh exige root para host válido" {
  [ "$(id -u)" -ne 0 ] || skip "rodando como root"
  run "$INSTALL" vpn.example.com
  [ "$status" -eq 1 ]
  [[ "$output" == *"sudo"* ]]
}
