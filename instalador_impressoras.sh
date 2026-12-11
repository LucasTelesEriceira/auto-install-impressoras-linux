#!/bin/bash

# ==============================================================================
# Automatização Completa: Impressoras (Com Configuração Externa JSON)
# ==============================================================================

if [ "$EUID" -ne 0 ]; then
  echo "ERRO: Por favor, execute este script como Administrador (sudo)."
  echo "Comando: sudo ./instalador_impressoras.sh"
  exit
fi

# Obtém o diretório real onde o script reside
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
JSON_FILE="$SCRIPT_DIR/impressoras.json"

while [[ $# -gt 0 ]]; do
  case "$1" in
    -c|--config)
      if [[ $# -lt 2 ]]; then
        echo "ERRO: informe o caminho do arquivo JSON após $1."
        exit 1
      fi
      JSON_FILE="$2"
      shift 2
      ;;
    -h|--help)
      echo "Uso: sudo ./instalador_impressoras.sh [--config /caminho/para/impressoras.json]"
      exit 0
      ;;
    *)
      echo "ERRO: opção desconhecida: $1"
      echo "Uso: sudo ./instalador_impressoras.sh [--config /caminho/para/impressoras.json]"
      exit 1
      ;;
  esac
done

if [ ! -f "$JSON_FILE" ]; then
    echo "ERRO: Arquivo '$JSON_FILE' não encontrado!"
    echo "Crie o seu a partir do exemplo:"
    echo "  cp \"$SCRIPT_DIR/impressoras.example.json\" \"$SCRIPT_DIR/impressoras.json\""
    echo "Ou informe outro arquivo com: sudo ./instalador_impressoras.sh --config /caminho/impressoras.json"
    exit 1
fi

echo "========================================================"
echo "   INSTALADOR AUTOMÁTICO: IMPRESSORAS (VERSÃO JSON)"
echo "========================================================"
echo ""

# Usamos o SUDO_USER para saber qual usuário chamou o sudo, ou caímos pro logname
USUARIO_REAL=${SUDO_USER:-$(logname)}

echo "[1/4] Verificando e Instalando Drivers Base e Utilitários..."
# Instala drivers da Brother, Epson e Canon (cnijfilter2 para fallback quando Canon estiver offline)
sudo -u "$USUARIO_REAL" yay -S --noconfirm --needed brother-dcp-l2540dw-lpr-bin brother-dcp-l2540dw-cups-bin epson-inkjet-printer-escpr cnijfilter2 jq

# Remove eventual workaround antigo de cupsBackSide: Rotated (corrigido na raiz em libcupsfilters >= 2.2.1.r80)
if [ -f "/usr/share/cups/model/canongx7000.ppd" ] && grep -q "cupsBackSide: Rotated" "/usr/share/cups/model/canongx7000.ppd"; then
    sed -i '/\*cupsBackSide: Rotated/d' "/usr/share/cups/model/canongx7000.ppd"
fi

echo ""
echo "[2/4] Configurando CUPS e Avahi como Servidor de Rede..."
# Desativa o cups-browsed para evitar a criação automática de filas 'implicitclass://' que ignoram cópias, duplex e orientação
systemctl disable --now cups-browsed 2>/dev/null
systemctl mask cups-browsed 2>/dev/null
systemctl enable --now cups
systemctl enable --now avahi-daemon 2>/dev/null
cupsctl --remote-any --share-printers ErrorPolicy=retry-job MaxClients=500 --no-debug-logging

# Função auxiliar para instalar impressoras
instalar_impressora() {
    NOME=$1
    IP=$2
    MODELO=$3
    PPD=$4
    
    # Validações básicas
    if [ -z "$IP" ] || [ "$IP" == "null" ]; then
        echo " -> ⚠️  Aviso: Impressora '$NOME' ignorada (IP não definido ou nulo)."
        return
    fi
    
    echo " -> Configurando: $NOME ($MODELO) no IP $IP"

    # Checa conectividade rápida com o IP da impressora (timeout 1 segundo)
    if ! ping -c 1 -W 1 "$IP" >/dev/null 2>&1; then
        echo "    ⚠️  Atenção: O IP $IP não respondeu ao ping (impressora offline ou bloqueando ICMP)."
    fi

    lpadmin -x "$NOME" 2>/dev/null
    
    # Cria a impressora com a Descrição (-D) igual ao Nome da impressora
    if [ "$PPD" == "everywhere" ]; then
        if ! lpadmin -p "$NOME" -E -v "ipp://$IP/ipp/print" -m everywhere -D "$NOME" 2>/dev/null; then
            echo "    ⚠️  '$NOME' ($IP) não respondeu ao IPP Everywhere (pode estar desligada). Aplicando PPD local de fallback..."
            if [[ "${MODELO^^}" == *"GX70"* ]] && [ -f "/usr/share/cups/model/canongx7000.ppd" ]; then
                lpadmin -p "$NOME" -E -v "ipp://$IP/ipp/print" -P "/usr/share/cups/model/canongx7000.ppd" -D "$NOME"
            else
                lpadmin -p "$NOME" -E -v "ipp://$IP/ipp/print" -m "drv:///sample.drv/generic.ppd" -D "$NOME"
            fi
        fi
    elif [[ "$PPD" == /* ]]; then
        if [[ "${MODELO^^}" == *"CANON"* || "${MODELO^^}" == *"GX70"* ]]; then
            lpadmin -p "$NOME" -E -v "ipp://$IP/ipp/print" -P "$PPD" -D "$NOME"
        else
            lpadmin -p "$NOME" -E -v "socket://$IP:9100" -P "$PPD" -D "$NOME"
        fi
    else
        lpadmin -p "$NOME" -E -v "socket://$IP:9100" -m "$PPD" -D "$NOME"
    fi
    
    # Força A4, habilita compartilhamento na rede, retry-job e corrige bug de múltiplas cópias via software no CUPS
    lpadmin -p "$NOME" -E -o PageSize=A4 -o media=A4 -o printer-is-shared=true -o cupsManualCopies=true -o printer-error-policy=retry-job
    cupsenable "$NOME" 2>/dev/null
    cupsaccept "$NOME" 2>/dev/null

    # Garante que não reste workaround antigo de cupsBackSide: Rotated no PPD da fila
    if [ -f "/etc/cups/ppd/$NOME.ppd" ] && grep -q "cupsBackSide: Rotated" "/etc/cups/ppd/$NOME.ppd"; then
        sed -i '/\*cupsBackSide: Rotated/d' "/etc/cups/ppd/$NOME.ppd"
    fi
}

echo ""
echo "[3/4] Instalando e Configurando Impressoras a partir do JSON..."

# Lê o JSON com jq e itera sobre cada impressora do array
jq -c '.impressoras[]' "$JSON_FILE" | while read -r imp; do
    NOME_JSON=$(echo "$imp" | jq -r '.nome')
    IP_JSON=$(echo "$imp" | jq -r '.ip')
    MODELO_JSON=$(echo "$imp" | jq -r '.modelo')
    PPD_JSON=$(echo "$imp" | jq -r '.ppd')
    
    instalar_impressora "$NOME_JSON" "$IP_JSON" "$MODELO_JSON" "$PPD_JSON"
done

echo ""
echo "[4/4] Finalizando Configurações..."
systemctl restart cups

echo "========================================================"
echo "   ✅ Instalação Concluída com Sucesso!"
echo "   Todas as impressoras do JSON foram configuradas."
echo "========================================================"
echo ""
echo "Resumo das impressoras e configuração de folha (A4):"
echo "--------------------------------------------------------"
for printer in $(lpstat -p | awk '{print $2}'); do
    echo "🖨️  Impressora: $printer"
    
    # Extrai a configuração de tamanho do papel dinamicamente do lpoptions
    TAMANHO=$(lpoptions -p "$printer" -l 2>/dev/null | grep -i '^PageSize' | grep -o '\*[a-zA-Z0-9_-]*' | tr -d '*')
    
    # Fallback caso a impressora não reporte PageSize tradicional
    if [ -z "$TAMANHO" ]; then
        TAMANHO="Configuração Padrão do Sistema (A4)"
    fi
    
    echo "    Tamanho do Papel configurado: $TAMANHO"
    echo "--------------------------------------------------------"
done
echo ""
echo "Tudo pronto! Você já pode fechar o terminal."
