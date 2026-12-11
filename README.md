# Auto Instalador de Impressoras e Scanners Linux (CUPS + SANE) 🖨️🐧

Scripts de automação para instalação em lote de **impressoras de rede (CUPS)** e **scanners de rede (SANE)** em ambientes Linux (escolas, escritórios e empresas), usando configuração externa via JSON.

## ✨ Funcionalidades

### Impressoras (`instalador_impressoras.sh`)
- Instalação automatizada de drivers nativos (Brother, Epson, Canon) via `yay` / AUR.
- Suporte a **Driverless (IPP Everywhere)** e PPDs específicos por fabricante.
- Desativação do `cups-browsed` para evitar filas fantasmas `implicitclass://` que ignoram cópias, duplex e orientação.
- Padronização de folha **A4**, cópias por software (`cupsManualCopies=true`) e política de reenvio (`ErrorPolicy=retry-job`).

### Scanners (`instalador_scanners.sh`)
- Compatível com **Arch / Manjaro / BigLinux** (`pacman`/`yay`/`paru`), **Debian / Ubuntu** (`apt`) e **Fedora / openSUSE** (`dnf`/`zypper`).
- Suporte a múltiplos protocolos de rede no mesmo arquivo JSON:
  - **AirScan / eSCL (`escl-http`, `escl-https`, `escl`, `wsd`)** via `sane-airscan` (ex.: Canon MAXIFY GX70xx, Epson L4260, HP/Brother modernas).
  - **Epson ESC/I-2 (`epsonds`)** com desativação automática do `net autodiscovery` do `epson2` (resolve o erro clássico `sane_start: Error during device I/O` em Epson EcoTank como L3250).
  - **Brother (`brscan4`)** via `brsaneconfig4` (ex.: Brother DCP-L2540DW).
- Remoção de duplicidade (`escl` redundante desativado no `/etc/sane.d/dll.conf`), backups automáticos (`/etc/sane.d/*.bak.*`) e modo **`--dry-run`** para simulação segura.

---

## ⚙️ Como Usar

### 1. Clonar e criar sua configuração local
O arquivo real `impressoras.json` é ignorado pelo `.gitignore` para que você nunca publique IPs ou nomes internos da sua rede por engano.

```bash
git clone https://github.com/LucasTelesEriceira/auto-install-impressoras-linux.git
cd auto-install-impressoras-linux
cp impressoras.example.json impressoras.json
```

Edite `impressoras.json` com os equipamentos da sua rede:

| Campo | Obrigatório | Descrição |
| :--- | :--- | :--- |
| `nome` | Sim | Nome da fila/scanner (sem espaços, ex.: `IMP_RECEPCAO`). |
| `ip` | Sim | Endereço IP fixo na rede local. Se vazio, o equipamento é ignorado. |
| `modelo` | Sim | Nome/modelo do equipamento (ex.: `Canon MAXIFY GX7010`). |
| `ppd` | Impressora | `everywhere` (IPP Driverless), caminho absoluto de PPD ou driver do `lpinfo -m`. |
| `scanner` | Opcional | `escl-http`, `escl-https`, `escl`, `wsd`, `epsonds`, `brscan4` ou `none`. Se omitido, o script tenta inferir pelo campo `modelo`. |
| `scanner_url` | Opcional | URL customizada de eSCL/WSD (ex.: `http://192.168.0.10:8080/eSCL`). |
| `scanner_model` | Opcional | Nome exato do modelo para `brsaneconfig4` (ex.: `DCP-L2540DW`). |

### 2. Instalar Impressoras (CUPS)
```bash
sudo ./instalador_impressoras.sh
```

### 3. Instalar Scanners (SANE)
Você pode simular antes sem alterar o sistema:
```bash
bash ./instalador_scanners.sh --dry-run
```

E então aplicar a configuração (pode rodar como usuário comum — o script pede `sudo` automaticamente e roda `yay` como usuário não-root):
```bash
bash ./instalador_scanners.sh
```

---

## 🔒 Uso com Repositório Privado de Configuração

Para ambientes corporativos ou escolares, recomenda-se manter **este repositório público** apenas com os scripts e armazenar o `impressoras.json` real em um **repositório privado** separado. Ambos os scripts aceitam `--config`:

```bash
sudo ./instalador_impressoras.sh --config /caminho/repo-privado/impressoras.json
bash ./instalador_scanners.sh --config /caminho/repo-privado/impressoras.json
```

---

## 📝 Notas por Distribuição
- **Arch / Manjaro / BigLinux:** suporte completo (incluindo instalação automática de `brscan4` via `yay`/`paru`).
- **Debian / Ubuntu / Fedora / openSUSE:** o `instalador_scanners.sh` instala `sane`, `sane-airscan` e `jq` automaticamente; para scanners Brother antigos que exigem `brscan4`, instale o pacote `.deb`/`.rpm` oficial do site da Brother e rode o script novamente.
- O `instalador_impressoras.sh` usa `yay` por padrão para drivers de impressão; em Debian/Ubuntu, substitua a linha de instalação de pacotes pelo equivalente `apt`.
