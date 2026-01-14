#!/bin/bash

# Cores
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' 

# Log de falhas
ERROS_REQUISITOS=""

clear
echo -e "${BLUE}=========================================================================================${NC}"
echo -e "${BLUE}                CHECKLIST DE INFRAESTRUTURA - WANGUARD (SAGE)                        ${NC}"
echo -e "${BLUE}=========================================================================================${NC}"
printf "${CYAN}%-18s | %-14s | %-14s | %-12s | %-12s${NC}\n" "RECURSO" "MÍNIMO" "RECOMENDADO" "ATUAL" "AVALIAÇÃO"
echo -e "-------------------|----------------|----------------|--------------|------------"

# --- 1. SISTEMA OPERACIONAL ---
OS_VER=$(grep "VERSION_ID" /etc/os-release | cut -d'"' -f2 | tr -d '"')
OS_REQ="24.04"
if [ "$OS_VER" == "$OS_REQ" ]; then
    STATUS_OS="${GREEN}APROVADO${NC}"
else
    STATUS_OS="${RED}REPROVADO${NC}"
    ERROS_REQUISITOS+="- SO: Necessário Ubuntu 24.04 LTS (Detectado: $OS_VER)\n"
fi
printf "%-18s | %-14s | %-14s | %-12s | %b\n" "Ubuntu Server" "24.04" "24.04" "$OS_VER" "$STATUS_OS"

# --- 2. CPU ---
CPU_CORES=$(nproc)
if [ "$CPU_CORES" -ge 16 ]; then STATUS_CPU="${GREEN}APROVADO (IDEAL)${NC}";
elif [ "$CPU_CORES" -ge 8 ]; then STATUS_CPU="${YELLOW}APROVADO (MIN)${NC}";
else 
    STATUS_CPU="${RED}REPROVADO${NC}"
    ERROS_REQUISITOS+="- CPU: Necessário mínimo 8 vCPUs (Detectado: $CPU_CORES)\n"
fi
printf "%-18s | %-14s | %-14s | %-12s | %b\n" "CPU (CORES)" "8 vCPU" "16 vCPU" "$CPU_CORES" "$STATUS_CPU"

# --- 3. MEMÓRIA RAM (Precisão em Bytes) ---
RAM_TOTAL_KB=$(grep MemTotal /proc/meminfo | awk '{print $2}')
RAM_GB=$(( (RAM_TOTAL_KB + 524288) / 1048576 )) # Arredondamento matemático
if [ "$RAM_GB" -ge 30 ]; then STATUS_RAM="${GREEN}APROVADO (IDEAL)${NC}";
elif [ "$RAM_GB" -ge 14 ]; then STATUS_RAM="${YELLOW}APROVADO (MIN)${NC}";
else 
    STATUS_RAM="${RED}REPROVADO${NC}"
    ERROS_REQUISITOS+="- RAM: Necessário mínimo 16GB (Detectado: ${RAM_GB}GB)\n"
fi
printf "%-18s | %-14s | %-14s | %-12s | %b\n" "RAM (GB)" "16 GB" "32 GB" "${RAM_GB}GB" "$STATUS_RAM"

# --- 4. ARMAZENAMENTO (Versão Ultra-Compatível) ---
# 1. Descobre qual é o device da raiz (ex: /dev/sda3 ou /dev/mapper/...)
ROOT_DEV=$(findmnt -n -o SOURCE /)

# 2. Pega o tamanho em bytes e converte para GB
DISK_BYTES=$(lsblk -b -n -o SIZE "$ROOT_DEV" | head -n1)
DISK_GB_REAL=$(( DISK_BYTES / 1024 / 1024 / 1024 ))

if [ "$DISK_GB_REAL" -ge 470 ]; then 
    STATUS_DISK="${GREEN}APROVADO (IDEAL)${NC}"
elif [ "$DISK_GB_REAL" -ge 230 ]; then 
    STATUS_DISK="${YELLOW}APROVADO (MIN)${NC}"
else 
    STATUS_DISK="${RED}REPROVADO${NC}"
    ERROS_REQUISITOS+="- DISCO: Espaço insuficiente na raiz / (Detectado: ${DISK_GB_REAL}GB)\n"
fi
printf "%-18s | %-14s | %-14s | %-12s | %b\n" "DISCO (/)" "240 GB" "480 GB" "${DISK_GB_REAL}GB" "$STATUS_DISK"
# --- 5. DISCARD / THIN PROVISIONING ---
# O comando fstrim pode falhar se não for LVM/SSD, então capturamos o erro
DISCARD_TEST=$(fstrim -v / 2>&1 | grep -i "trimmed" | wc -l)
if [ "$DISCARD_TEST" -eq 0 ]; then
    STATUS_DSC="${GREEN}APROVADO${NC}"; DSC_MSG="OFF"
else
    STATUS_DSC="${RED}REPROVADO${NC}"; DSC_MSG="ATIVO"
    ERROS_REQUISITOS+="- VIRTUALIZAÇÃO: Desabilitar Discard/Thin Provisioning no Hypervisor\n"
fi
printf "%-18s | %-14s | %-14s | %-12s | %b\n" "Discard/Thin" "OFF" "OFF" "$DSC_MSG" "$STATUS_DSC"

echo -e "-------------------|----------------|----------------|--------------|------------"
echo -e "${CYAN}Executando Benchmark de I/O (Timeout 30s)...${NC}"

# Benchmark com timeout para não travar o script
timeout 30s dd if=/dev/zero of=test_wanguard bs=1G count=1 oflag=dsync > w_log 2>&1
W_RAW=$(grep -oE '[0-9.]+ [MBG]+/s' w_log | tail -1)
sync; echo 3 > /proc/sys/vm/drop_caches
timeout 30s dd if=test_wanguard of=/dev/null bs=1G count=1 > r_log 2>&1
R_RAW=$(grep -oE '[0-9.]+ [MBG]+/s' r_log | tail -1)
rm -f test_wanguard w_log r_log

to_mb_s() {
    local raw=$1
    if [[ -z "$raw" ]]; then echo 0; return; fi
    local num=$(echo $raw | awk '{print $1}')
    local unit=$(echo $raw | awk '{print $2}')
    if [[ "$unit" == "GB/s" ]]; then echo "$num" | awk '{print int($1 * 1024)}'
    else echo "$num" | awk '{print int($1)}'; fi
}

W_SPEED=$(to_mb_s "$W_RAW")
R_SPEED=$(to_mb_s "$R_RAW")

[ "$W_SPEED" -ge 450 ] && STATUS_W="${GREEN}APROVADO${NC}" || { STATUS_W="${RED}REPROVADO${NC}"; ERROS_REQUISITOS+="- PERFORMANCE: Escrita lenta ($W_RAW)\n"; }
[ "$R_SPEED" -ge 500 ] && STATUS_R="${GREEN}APROVADO${NC}" || { STATUS_R="${RED}REPROVADO${NC}"; ERROS_REQUISITOS+="- PERFORMANCE: Leitura lenta ($R_RAW)\n"; }

printf "%-18s | %-14s | %-14s | %-12s | %b\n" "Leitura Disco" "500 MB/s" "2100 MB/s" "${R_RAW:-0 MB/s}" "$STATUS_R"
printf "%-18s | %-14s | %-14s | %-12s | %b\n" "Escrita Disco" "450 MB/s" "1700 MB/s" "${W_RAW:-0 MB/s}" "$STATUS_W"

echo -e "-------------------|----------------|----------------|--------------|------------"

# --- 6. REDE (Busca robusta) ---
IP_V6=$(ip -6 addr show scope global | grep "/126" | awk '{print $2}' | head -n 1)
IP_V4=$(ip -4 addr show | grep "/30" | awk '{print $2}' | head -n 1)

[ -n "$IP_V6" ] && STATUS_V6="${GREEN}APROVADO${NC}" || { STATUS_V6="${RED}REPROVADO${NC}"; ERROS_REQUISITOS+="- REDE: IPv6 /126 ausente\n"; }
[ -n "$IP_V4" ] && STATUS_V4="${GREEN}APROVADO${NC}" || { STATUS_V4="${RED}REPROVADO${NC}"; ERROS_REQUISITOS+="- REDE: IPv4 /30 ausente\n"; }

printf "%-18s | %-14s | %-14s | %-12s | %b\n" "IPv6 Global" "/126" "/126" "${IP_V6:-N/A}" "$STATUS_V6"
printf "%-18s | %-14s | %-14s | %-12s | %b\n" "IPv4 Privado" "/30" "/30" "${IP_V4:-N/A}" "$STATUS_V4"

echo -e "${BLUE}=========================================================================================${NC}"

if [ -n "$ERROS_REQUISITOS" ]; then
    echo -e "\n${RED}⚠️  AMBIENTE REPROVADO${NC}"
    echo -e "--------------------------------------------------------------------------------"
    echo -e "Olá, o ambiente atual não atende aos requisitos (Padrão Sage Networks)."
    echo -e "Ajustes necessários:\n"
    echo -e -n "$ERROS_REQUISITOS"
    echo -e "--------------------------------------------------------------------------------"
else
    echo -e "\n${GREEN}✅ AMBIENTE APROVADO!${NC}\n"
fi
You have new mail in /var/mail/root

