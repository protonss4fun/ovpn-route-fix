---
title: ovpn-route-fix
date: 2026-12-11
status: stable
tags: [macos, openvpn, vpn, launchd]
---

# ovpn-route-fix

> [!warning]
> Repositório arquivado. A versão mantida fica no GitLab interno da pay2b, no grupo `devops`.

Corrige o OpenVPN Connect no macOS quando a VPN para de conectar depois de uma troca de rede e só volta reiniciando o Mac. Um LaunchDaemon apaga a rota velha para o servidor da VPN a cada troca de rede.

**Para quem:** quem usa OpenVPN Connect no macOS e troca de Wi-Fi ou cabo com frequência. Ao terminar de ler, você instala a correção e sabe como conferir e remover.

## Instale

```bash
git clone https://github.com/protonss4fun/ovpn-route-fix.git
cd ovpn-route-fix
sudo ./install.sh vpn.suaempresa.com
```

Troque `vpn.suaempresa.com` pelo host do servidor da sua VPN; ele aparece no perfil do OpenVPN Connect. O instalador resolve o IP desse host e grava os dois no LaunchDaemon.

Para remover:

```bash
sudo ./install.sh --uninstall
```

## O problema

Ao conectar, o OpenVPN Connect cria uma rota direta até o servidor da VPN pelo gateway da rede atual (a rota de bypass). Na troca de rede, o agente dele (`ovpnagent`) pode recriar essa rota com o gateway da rede anterior. Nas tentativas seguintes ele vê que a rota existe e não a corrige.

O resultado: os pacotes até o servidor vão para um gateway que não existe mais. O log mostra `NETWORK_SEND_ERROR` e `CONNECTION_TIMEOUT`. Reiniciar resolve só porque limpa a tabela de rotas.

Visto no OpenVPN Connect 3.8.1, macOS 15.5.

```bash
netstat -rn -f inet | grep -E '^default|<ip-do-servidor>'
```

Se a linha do servidor tem um gateway diferente do `default`, é este problema.

## Como funciona

```mermaid
flowchart LR
  A[troca de rede ou a cada 30 s] --> B[resolve o host da VPN]
  B --> C{existe rota /32 para o servidor?}
  C -- não --> F[nada a fazer]
  C -- sim --> D{gateway e interface são de um default atual?}
  D -- sim --> F
  D -- não --> E[apaga a rota]
  E --> G[OpenVPN recria com o gateway certo]
```

- Roda quando `/var/run/resolv.conf` muda e a cada 30 s. A correção acontece em até 30 s depois da troca de rede, mesmo quando o agente recria a rota velha depois dela.
- Confere todos os IPs que o DNS devolve para o host da VPN, mais o `VPN_SERVER_IP`.
- Só apaga rota estática por gateway (flags `G` e `S`) para o servidor da VPN, fora de `utun`, e só quando o par gateway + interface não é nenhum default atual. Com a VPN conectada e a rota certa, não toca em nada.
- Sem gateway default (rede subindo), ou sem resposta do DNS e sem IP configurado, não faz nada e espera a próxima execução.

| Arquivo instalado | Conteúdo |
|---|---|
| `/Library/PrivilegedHelperTools/ovpn-route-fix.sh` | o script, num diretório só de root porque roda como root |
| `/Library/LaunchDaemons/local.ovpn-route-fix.plist` | o LaunchDaemon, com `VPN_HOST` e `VPN_SERVER_IP` |

## Confira

Ver quando ele apagou uma rota:

```bash
log show --last 1d --predicate 'eventMessage CONTAINS "rota velha"' --style compact
```

Ver se o serviço está carregado:

```bash
sudo launchctl print system/local.ovpn-route-fix | grep -E 'state|last exit'
```

> [!note]
> Se o IP do servidor da VPN mudar, o script segue o DNS. `VPN_SERVER_IP` só é usado quando o DNS não responde. Para atualizá-lo, rode o instalador de novo.

## Quando não usar

- VPN em full tunnel (todo o tráfego pela VPN): o script não foi testado nesse cenário.
- Outro cliente que não o OpenVPN Connect: o problema e a correção são do `ovpnagent`.

## Desenvolvimento

Os testes usam [bats](https://github.com/bats-core/bats-core) com `netstat`, `route`, `dig` e `logger` falsos; não mexem na rede.

```bash
brew install bats-core
bats ovpn-route-fix.bats
```
