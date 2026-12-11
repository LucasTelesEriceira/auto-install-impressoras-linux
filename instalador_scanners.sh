#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Auto Instalador de Scanners de Rede Linux (SANE + AirScan + epsonds + brscan4)
# Compatível com Arch / Manjaro / BigLinux, Debian / Ubuntu e Fedora / openSUSE.
# Lê a configuração externa de um arquivo JSON (padrão: ./impressoras.json).
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
JSON_FILE="$SCRIPT_DIR/impressoras.json"
DRY_RUN=false
KEEP_DISCOVERY=false

usage() {
  cat << EOF
Uso: bash $(basename "$0") [opções]

Opções:
  -c, --config <arquivo.json>  Caminho do JSON com a lista de impressoras/scanners
                               (padrão: $SCRIPT_DIR/impressoras.json)
      --dry-run                Apenas simula e exibe o que seria configurado (não altera o sistema)
      --keep-discovery         Mantém autodescoberta mDNS/WSD ativa no sane-airscan
  -h, --help                   Exibe esta ajuda

Valores aceitos no campo opcional "scanner" do JSON:
  escl-http   -> Registra http://<IP>/eSCL no sane-airscan (ex: Canon MAXIFY GX70xx)
  escl-https  -> Registra https://<IP>/eSCL no sane-airscan (ex: Epson L4260)
  escl        -> Usa "scanner_url" (se informado) ou http://<IP>/eSCL no sane-airscan
  epsonds     -> Registra net <IP> no /etc/sane.d/epsonds.conf (ex: Epson L3250 / ESC/I-2)
  brscan4     -> Registra via brsaneconfig4 (ex: Brother DCP-L2540DW)
  none        -> Ignora o equipamento na configuração de scanner

Se o campo "scanner" for omitido, o script tenta inferir pelo campo "modelo".
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -c|--config)
      [[ $# -lt 2 ]] && { echo "ERRO: informe o caminho do arquivo após $1"; exit 1; }
      JSON_FILE="$2"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    --keep-discovery)
      KEEP_DISCOVERY=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERRO: opção desconhecida: $1"
      usage
      exit 1
      ;;
  esac
done

if [[ ! -f "$JSON_FILE" ]]; then
  echo "ERRO: arquivo de configuração '$JSON_FILE' não encontrado."
  echo "Crie o seu a partir do exemplo:"
  echo "  cp \"$SCRIPT_DIR/impressoras.example.json\" \"$SCRIPT_DIR/impressoras.json\""
  echo "Ou informe outro caminho com: bash $(basename "$0") --config /caminho/impressoras.json"
  exit 1
fi

detect_pkg_manager() {
  if command -v pacman >/dev/null 2>&1; then
    echo "arch"
  elif command -v apt-get >/dev/null 2>&1; then
    echo "debian"
  elif command -v dnf >/dev/null 2>&1; then
    echo "fedora"
  elif command -v zypper >/dev/null 2>&1; then
    echo "opensuse"
  else
    echo "unknown"
  fi
}

detect_aur_helper() {
  if command -v yay >/dev/null 2>&1; then
    echo "yay"
  elif command -v paru >/dev/null 2>&1; then
    echo "paru"
  else
    echo ""
  fi
}

PKG_FAMILY="$(detect_pkg_manager)"
AUR_HELPER="$(detect_aur_helper)"

if ! $DRY_RUN; then
  if [[ "$EUID" -eq 0 ]]; then
    USUARIO_REAL="${SUDO_USER:-$(logname 2>/dev/null || true)}"
    if [[ -z "$USUARIO_REAL" || "$USUARIO_REAL" == "root" ]]; then
      echo "ERRO: execute como usuário comum (bash $(basename "$0")) ou via sudo a partir de um usuário não-root."
      exit 1
    fi
    AS_ROOT=()
    AS_USER=(sudo -u "$USUARIO_REAL")
  else
    USUARIO_REAL="$(id -un)"
    echo "[1/6] Validando permissão de administrador (sudo)..."
    sudo -v
    AS_ROOT=(sudo)
    AS_USER=()
  fi
fi

if ! command -v jq >/dev/null 2>&1; then
  if $DRY_RUN; then
    echo "ERRO: 'jq' é necessário para ler o JSON (mesmo em --dry-run)."
    exit 1
  fi
  echo "Instalando 'jq' para leitura do JSON..."
  case "$PKG_FAMILY" in
    arch)     "${AS_ROOT[@]}" pacman -S --noconfirm --needed jq ;;
    debian)   "${AS_ROOT[@]}" apt-get update && "${AS_ROOT[@]}" apt-get install -y jq ;;
    fedora)   "${AS_ROOT[@]}" dnf install -y jq ;;
    opensuse) "${AS_ROOT[@]}" zypper --non-interactive install jq ;;
    *)        echo "ERRO: instale 'jq' manualmente antes de continuar."; exit 1 ;;
  esac
fi

echo "========================================================"
echo "   AUTO INSTALADOR DE SCANNERS DE REDE (LINUX / SANE)"
echo "========================================================"
echo "Configuração: $JSON_FILE"
echo "Sistema detectado: $PKG_FAMILY"
$DRY_RUN && echo "Modo: DRY-RUN (nenhuma alteração será aplicada)"
echo ""

AIRSCAN_LINES=()
EPSONDS_IPS=()
BROTHER_ENTRIES=()
SKIPPED_NAMES=()

while IFS=$'\t' read -r NOME IP MODELO SCANNER SCANNER_URL SCANNER_MODEL; do
  [[ -z "$IP" || "$IP" == "null" ]] && { SKIPPED_NAMES+=("${NOME:-sem-nome} (sem IP)"); continue; }

  SCANNER_LC="${SCANNER,,}"
  MODELO_UP="${MODELO^^}"

  # Inferência automática caso o campo "scanner" não exista no JSON
  if [[ -z "$SCANNER_LC" || "$SCANNER_LC" == "null" || "$SCANNER_LC" == "auto" ]]; then
    if [[ "$MODELO_UP" == *"CANON"* || "$MODELO_UP" == *"GX70"* ]]; then
      SCANNER_LC="escl-http"
    elif [[ "$MODELO_UP" == *"L4260"* ]]; then
      SCANNER_LC="escl-https"
    elif [[ "$MODELO_UP" == *"EPSON"* ]]; then
      SCANNER_LC="epsonds"
    elif [[ "$MODELO_UP" == *"BROTHER"* ]]; then
      SCANNER_LC="brscan4"
    else
      SCANNER_LC="escl-http"
    fi
  fi

  case "$SCANNER_LC" in
    none|false|off|disabled)
      SKIPPED_NAMES+=("$NOME (scanner=none)")
      ;;
    escl-http)
      URL="${SCANNER_URL:-http://${IP}/eSCL}"
      [[ "$URL" == "null" ]] && URL="http://${IP}/eSCL"
      AIRSCAN_LINES+=("\"${NOME} (${MODELO})\" = ${URL}, eSCL")
      ;;
    escl-https)
      URL="${SCANNER_URL:-https://${IP}/eSCL}"
      [[ "$URL" == "null" ]] && URL="https://${IP}/eSCL"
      AIRSCAN_LINES+=("\"${NOME} (${MODELO})\" = ${URL}, eSCL")
      ;;
    escl)
      URL="${SCANNER_URL:-http://${IP}/eSCL}"
      [[ "$URL" == "null" ]] && URL="http://${IP}/eSCL"
      AIRSCAN_LINES+=("\"${NOME} (${MODELO})\" = ${URL}, eSCL")
      ;;
    wsd)
      URL="${SCANNER_URL:-http://${IP}:80/wsd}"
      [[ "$URL" == "null" ]] && URL="http://${IP}:80/wsd"
      AIRSCAN_LINES+=("\"${NOME} (${MODELO})\" = ${URL}, WSD")
      ;;
    epsonds)
      EPSONDS_IPS+=("$IP")
      ;;
    brscan4)
      if [[ -n "$SCANNER_MODEL" && "$SCANNER_MODEL" != "null" ]]; then
        MODELO_BR="$SCANNER_MODEL"
      else
        MODELO_BR="$(echo "$MODELO" | sed -E 's/^[Bb][Rr][Oo][Tt][Hh][Ee][Rr][[:space:]]+//')"
      fi
      BROTHER_ENTRIES+=("${NOME}|${MODELO_BR}|${IP}")
      ;;
    *)
      echo " ⚠️  Aviso: tipo de scanner desconhecido '$SCANNER' em '$NOME' — ignorado."
      SKIPPED_NAMES+=("$NOME (tipo desconhecido: $SCANNER)")
      ;;
  esac
done < <(jq -r '.impressoras[] | [
  (.nome // ""),
  (.ip // ""),
  (.modelo // ""),
  (.scanner // ""),
  (.scanner_url // ""),
  (.scanner_model // "")
] | @tsv' "$JSON_FILE")

if $DRY_RUN; then
  echo "--- /etc/sane.d/airscan.conf ---"
  if [[ ${#AIRSCAN_LINES[@]} -gt 0 ]]; then
    printf '%s\n' "${AIRSCAN_LINES[@]}"
  else
    echo "(nenhum dispositivo eSCL/WSD)"
  fi
  echo ""
  echo "--- /etc/sane.d/epsonds.conf ---"
  if [[ ${#EPSONDS_IPS[@]} -gt 0 ]]; then
    for ip in "${EPSONDS_IPS[@]}"; do echo "net $ip"; done
  else
    echo "(nenhum dispositivo epsonds)"
  fi
  echo ""
  echo "--- Brother (brscan4) ---"
  if [[ ${#BROTHER_ENTRIES[@]} -gt 0 ]]; then
    for entry in "${BROTHER_ENTRIES[@]}"; do
      IFS='|' read -r B_NOME B_MODELO B_IP <<< "$entry"
      echo "brsaneconfig4 -a name=${B_NOME} model=${B_MODELO} ip=${B_IP}"
    done
  else
    echo "(nenhum dispositivo brscan4)"
  fi
  if [[ ${#SKIPPED_NAMES[@]} -gt 0 ]]; then
    echo ""
    echo "--- Ignorados ---"
    printf ' - %s\n' "${SKIPPED_NAMES[@]}"
  fi
  exit 0
fi

echo "[2/6] Instalando pacotes base de scanner..."
case "$PKG_FAMILY" in
  arch)
    PKGS=(sane sane-airscan jq)
    if [[ ${#BROTHER_ENTRIES[@]} -gt 0 ]]; then
      if [[ -n "$AUR_HELPER" ]]; then
        "${AS_USER[@]}" "$AUR_HELPER" -S --noconfirm --needed "${PKGS[@]}" brscan4
      else
        "${AS_ROOT[@]}" pacman -S --noconfirm --needed "${PKGS[@]}"
        echo " ⚠️  Aviso: nenhum helper AUR (yay/paru) encontrado para instalar 'brscan4'."
      fi
    else
      "${AS_ROOT[@]}" pacman -S --noconfirm --needed "${PKGS[@]}"
    fi
    ;;
  debian)
    "${AS_ROOT[@]}" apt-get update
    "${AS_ROOT[@]}" apt-get install -y sane-utils sane-airscan jq
    ;;
  fedora)
    "${AS_ROOT[@]}" dnf install -y sane-backends sane-backends-drivers-scanners sane-airscan jq
    ;;
  opensuse)
    "${AS_ROOT[@]}" zypper --non-interactive install sane-backends sane-airscan jq
    ;;
  *)
    echo " ⚠️  Gerenciador de pacotes não reconhecido; assumindo que SANE e sane-airscan já estão instalados."
    ;;
esac

TS="$(date +%Y%m%d_%H%M%S)"

echo ""
echo "[3/6] Configurando /etc/sane.d/airscan.conf..."
if [[ ${#AIRSCAN_LINES[@]} -gt 0 ]]; then
  [[ -f /etc/sane.d/airscan.conf ]] && "${AS_ROOT[@]}" cp -a /etc/sane.d/airscan.conf "/etc/sane.d/airscan.conf.bak.${TS}"
  {
    echo "# Gerado automaticamente por instalador_scanners.sh"
    echo "[devices]"
    for line in "${AIRSCAN_LINES[@]}"; do
      echo "$line"
    done
    echo ""
    echo "[options]"
    if $KEEP_DISCOVERY; then
      echo "discovery = enable"
    else
      echo "discovery = disable"
      echo "ws-discovery = off"
    fi
    echo ""
    echo "[debug]"
    echo ""
    echo "[blacklist]"
  } | "${AS_ROOT[@]}" tee /etc/sane.d/airscan.conf >/dev/null
else
  echo " -> Nenhum scanner eSCL/WSD configurado no JSON; mantendo airscan.conf atual."
fi

echo "[4/6] Configurando Epson ESC/I-2 (epsonds) e evitando conflito com epson2..."
if [[ ${#EPSONDS_IPS[@]} -gt 0 ]]; then
  if [[ -f /etc/sane.d/epson2.conf ]]; then
    "${AS_ROOT[@]}" cp -a /etc/sane.d/epson2.conf "/etc/sane.d/epson2.conf.bak.${TS}"
    # Desativa net autodiscovery do epson2 (gera 'Error during device I/O' em EcoTank ESC/I-2)
    "${AS_ROOT[@]}" sed -i -E 's/^[[:space:]]*net[[:space:]]+autodiscovery/#net autodiscovery/' /etc/sane.d/epson2.conf
  fi

  [[ -f /etc/sane.d/epsonds.conf ]] && "${AS_ROOT[@]}" cp -a /etc/sane.d/epsonds.conf "/etc/sane.d/epsonds.conf.bak.${TS}"
  {
    echo "# Gerado automaticamente por instalador_scanners.sh (Epson ESC/I-2)"
    echo "usb"
    for ip in "${EPSONDS_IPS[@]}"; do
      echo "net $ip"
    done
  } | "${AS_ROOT[@]}" tee /etc/sane.d/epsonds.conf >/dev/null
else
  echo " -> Nenhum scanner epsonds no JSON."
fi

echo "[5/6] Ajustando /etc/sane.d/dll.conf e registrando Brother (brscan4)..."
if [[ -f /etc/sane.d/dll.conf ]]; then
  "${AS_ROOT[@]}" cp -a /etc/sane.d/dll.conf "/etc/sane.d/dll.conf.bak.${TS}"
  if [[ ${#AIRSCAN_LINES[@]} -gt 0 ]]; then
    # Desativa o backend 'escl' nativo redundante para evitar scanners duplicados com sane-airscan
    "${AS_ROOT[@]}" sed -i 's/^escl$/#escl/' /etc/sane.d/dll.conf
  fi
fi

if [[ ${#BROTHER_ENTRIES[@]} -gt 0 ]]; then
  if command -v brsaneconfig4 >/dev/null 2>&1; then
    if [[ -f /etc/sane.d/dll.conf ]] && ! grep -qx "brother4" /etc/sane.d/dll.conf && [[ ! -f /etc/sane.d/dll.d/brother4 ]]; then
      echo "brother4" | "${AS_ROOT[@]}" tee -a /etc/sane.d/dll.conf >/dev/null
    fi
    for entry in "${BROTHER_ENTRIES[@]}"; do
      IFS='|' read -r B_NOME B_MODELO B_IP <<< "$entry"
      echo " -> Registrando Brother: $B_NOME ($B_MODELO) em $B_IP"
      "${AS_ROOT[@]}" brsaneconfig4 -r "$B_NOME" >/dev/null 2>&1 || true
      "${AS_ROOT[@]}" brsaneconfig4 -a "name=${B_NOME}" "model=${B_MODELO}" "ip=${B_IP}"
    done
  else
    echo " ⚠️  'brsaneconfig4' não está instalado neste sistema ($PKG_FAMILY)."
    echo "    Para scanners Brother em Debian/Ubuntu/Fedora, baixe o pacote oficial 'brscan4' (.deb/.rpm) em:"
    echo "    https://support.brother.com (Driver Install Tool) e execute este script novamente."
  fi
fi

echo "[6/6] Garantindo digitalização local (saned.socket desativado) e validando..."
"${AS_ROOT[@]}" systemctl disable --now saned.socket >/dev/null 2>&1 || true

echo ""
echo "========================================================"
echo "   ✅ Configuração de scanners concluída!"
echo "========================================================"
if command -v brsaneconfig4 >/dev/null 2>&1 && [[ ${#BROTHER_ENTRIES[@]} -gt 0 ]]; then
  brsaneconfig4 -q | grep -A 10 "Devices on network" || true
  echo ""
fi
scanimage -L
