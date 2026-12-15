#!/usr/bin/env bash
# Apre un tunnel Azure Bastion (SKU Standard, tunneling abilitato) verso ogni
# VM web e genera l'inventario Ansible. Le VM non hanno IP pubblico: l'unico
# accesso amministrativo è Bastion (manuale PSN §3.2.5).
#
#   scripts/bastion-inventory.sh start   # apre i tunnel e scrive inventory/hosts.yml
#   scripts/bastion-inventory.sh stop    # chiude i tunnel
#
# Requisiti: az CLI autenticata (az login), estensione "bastion", jq, terraform.
set -euo pipefail

ANSIBLE_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TF_DIR="${TF_DIR:-$ANSIBLE_DIR/../terraform}"
STATE_DIR="$ANSIBLE_DIR/.tunnels"
INVENTORY="$ANSIBLE_DIR/inventory/hosts.yml"
BASE_PORT="${BASE_PORT:-2201}"
SSH_KEY="${SSH_KEY:-~/.ssh/id_rsa}"

stop_tunnels() {
  [[ -d "$STATE_DIR" ]] || return 0
  for pidfile in "$STATE_DIR"/*.pid; do
    [[ -e "$pidfile" ]] || continue
    kill "$(cat "$pidfile")" 2>/dev/null || true
    rm -f "$pidfile"
  done
  echo "Tunnel chiusi."
}

start_tunnels() {
  command -v jq >/dev/null || { echo "jq non trovato" >&2; exit 1; }
  local out
  out="$(terraform -chdir="$TF_DIR" output -json ansible)"

  if [[ "$(jq -r '.bastion_tunneling' <<<"$out")" != "true" ]]; then
    echo "Tunneling Bastion disabilitato (bastion_tunneling_enabled = false)." >&2
    echo "Usare il controller Ansible: vedi README, sezione 'Ansible senza tunneling'." >&2
    exit 1
  fi

  local bastion rg sub count
  bastion="$(jq -r '.bastion_name' <<<"$out")"
  rg="$(jq -r '.bastion_resource_group' <<<"$out")"
  sub="$(jq -r '.connectivity_sub' <<<"$out")"
  count="$(jq '.web_vms | length' <<<"$out")"

  if [[ "$count" -eq 0 ]]; then
    echo "Nessuna VM web negli output Terraform (cmk_key_id ancora null?)." >&2
    exit 1
  fi

  mkdir -p "$STATE_DIR"
  stop_tunnels >/dev/null

  {
    echo "# Generato da scripts/bastion-inventory.sh - non modificare a mano"
    echo "all:"
    echo "  vars:"
    echo "    ansible_ssh_private_key_file: $SSH_KEY"
    echo "    site_hostname: $(jq -r '.site_hostname' <<<"$out")"
    echo "    firewall_private_ip: $(jq -r '.firewall_private_ip' <<<"$out")"
    echo "    appgw_subnet_prefix: $(jq -r '.appgw_subnet_prefix' <<<"$out")"
    echo "    bastion_subnet_prefix: $(jq -r '.bastion_subnet_prefix' <<<"$out")"
    echo "    mgmt_subnet_prefix: $(jq -r '.mgmt_subnet_prefix' <<<"$out")"
    echo "  children:"
    echo "    web:"
    echo "      hosts:"
  } >"$INVENTORY"

  for i in $(seq 0 $((count - 1))); do
    local name id user port
    name="$(jq -r ".web_vms[$i].name" <<<"$out")"
    id="$(jq -r ".web_vms[$i].id" <<<"$out")"
    user="$(jq -r ".web_vms[$i].admin_user" <<<"$out")"
    port=$((BASE_PORT + i))

    az network bastion tunnel \
      --subscription "$sub" --name "$bastion" --resource-group "$rg" \
      --target-resource-id "$id" --resource-port 22 --port "$port" \
      >"$STATE_DIR/$name.log" 2>&1 &
    echo $! >"$STATE_DIR/$name.pid"

    {
      echo "        $name:"
      echo "          ansible_host: 127.0.0.1"
      echo "          ansible_port: $port"
      echo "          ansible_user: $user"
    } >>"$INVENTORY"
    echo "Tunnel $name -> 127.0.0.1:$port (pid $(cat "$STATE_DIR/$name.pid"))"
  done

  # Attende che le porte locali siano in ascolto
  for i in $(seq 0 $((count - 1))); do
    local port=$((BASE_PORT + i)) tries=0
    until nc -z 127.0.0.1 "$port" 2>/dev/null; do
      tries=$((tries + 1))
      [[ $tries -gt 30 ]] && { echo "Tunnel sulla porta $port non pronto: vedi $STATE_DIR/*.log" >&2; exit 1; }
      sleep 1
    done
  done
  echo "Inventario scritto in $INVENTORY"
}

case "${1:-}" in
  start) start_tunnels ;;
  stop) stop_tunnels ;;
  *) echo "Uso: $0 start|stop" >&2; exit 2 ;;
esac
