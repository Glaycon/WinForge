# 🛠️ WinForge

> 🚀 **A solução completa e definitiva para pós-formatação no Windows:** instale 74 programas em lote (apps essenciais, IAs como Antigravity/Claude/ChatGPT, IDEs, Roblox, Lightshot, IPTVnator e Suíte ArtCraft), explore o submenu dedicado da Suíte ArtCraft (`storytold`), aplique perfis automatizados, desinstale softwares com limpeza segura e otimize seu sistema em segundos.

<p align="center">
  <img src="https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6?style=for-the-badge&logo=windows&logoColor=white" alt="Windows 10/11">
  <img src="https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?style=for-the-badge&logo=powershell&logoColor=white" alt="PowerShell 5.1+">
  <img src="https://img.shields.io/badge/Winget-Oficial-0078D4?style=for-the-badge&logo=windows&logoColor=white" alt="Winget">
  <img src="https://img.shields.io/badge/Licen%C3%A7a-MIT-green?style=for-the-badge" alt="MIT License">
</p>

---

## ⚡ Execução Rápida (Copie e Cole)

Abra o **PowerShell como Administrador** e cole o comando abaixo:

```powershell
irm bit.ly/winforge | iex
```

> 💡 **Dica:** No Prompt de Comando (CMD) como Administrador, você também pode executar:
> ```cmd
> powershell -ExecutionPolicy Bypass -Command "irm bit.ly/winforge | iex"
> ```

---

## 🖥️ Preview da Interface

```
======================================================================
                               WINFORGE
                 Desenvolvido por Glaycon Oliveira
                    https://glaycon.github.io
                               v2.2.0
======================================================================

  --- 1. PROGRAMAS & DRIVERS ---
  [1]  Todos os Programas (Apps, IA, Dev, Jogos, ArtCraft)
  [2]  Atualizar Drivers pelo Windows Update
  [3]  Instalar Driver Booster
  [15] Suite ArtCraft (17 Apps Open Source - storytold)

  --- 2. PERFIS PREDEFINIDOS ---
  [4]  Perfil Basico / Home
  [5]  Perfil Gamer
  [6]  Perfil Desenvolvedor / Tech

  --- 3. OTIMIZACAO & MANUTENCAO ---
  [7]  Tweaks de Otimizacao & Desempenho
  [8]  Debloat (Remover Apps Nativos e Bloatware)
  [9]  Otimizacao de Rede (Cloudflare, Google, AdGuard ou DHCP)
  [10] Extras (Menu Classico Win11, Extensoes/Ocultos)
  [11] Desinstalar Programas (busca + limpeza segura)
  [12] Criar Atalho na Area de Trabalho (Fixar no PC)
  [13] Atualizar Todos os Programas Instalados (Winget)
  [14] Limpeza Pos-Formatacao (Temp, Update Cache, Lixeira)

  ----------------------------------------------------------------------
  [88] Visitar GitHub (https://glaycon.github.io)
  [0]  Sair
======================================================================
```

---

## 🔥 Principais Recursos

- 📦 **74 Programas Organizados em 12 Categorias:** Seleção múltipla (`1,5,9-13`), filtro rápido (`F` por nome, categoria ou descrição), detecção de apps já instalados (`[■]`), AnyDesk fixado na `v9.0.17` e presets salvos (`WinForge-Preset.json`).
- 🎨 **Suíte ArtCraft Completa (`[15]`):** Todos os 17 aplicativos open-source da organização [`storytold`](https://github.com/storytold) (ArtCraft Launcher, PhotoCraft, LightCraft, VectorCraft, DesignCraft, FilmCraft, EffectCraft, SoundCraft, PdfCraft, WordCraft, GridCraft, DeckCraft, CadCraft, MaterialCraft, TextureCraft, Craft Anything e ArtCraft Engine).
- 🛡️ **Motor Resiliente com Auto-Cura:** Validação automática do `winget` (instala via `aka.ms/getwinget` em Windows limpo se necessário), atualização de fontes, fallback direto/página oficial e log detalhado em `%TEMP%\WinForge\winforge.log`.
- 🗑️ **Desinstalador Inteligente e Seguro:** Paginação, ordenação por **Nome**, **Data**, **Tamanho** e **Último Uso** (Prefetch), proteção contra exclusão de pastas compartilhadas (`Microsoft`, `Adobe`, etc.) e confirmação explícita antes de apagar resíduos.
- 🚀 **Perfis Prontos:** Instalação em lote com barra de progresso para perfil **Básico**, **Gamer** (com DirectX, VC++, Steam, Discord, Epic, Afterburner e Roblox) ou **Desenvolvedor**.
- 🛠️ **Debloat, Rede & Manutenção:** Ponto de restauração opcional, preservação configurável dos serviços Xbox, escolha de DNS (Cloudflare, Google, AdGuard ou DHCP), atualização global via `winget upgrade --all` e limpeza pós-formatação.
- 📌 **Atalho Permanente com Auto-Update:** Opção `[12]` para fixar o **WinForge** na Área de Trabalho como Administrador, com aviso automático de novas versões.

---

## 📂 Estrutura do Repositório

| Arquivo | Descrição |
| :--- | :--- |
| [`WinForge.ps1`](WinForge.ps1) | Script principal com todo o menu interativo e motor de instalação |
| [`install.ps1`](install.ps1) | Launcher remoto responsável pelo comando em 1 linha |
| [`catalog.json`](catalog.json) | Catálogo sincronizado para atualização dinâmica remota |
| [`scripts/Test-Catalog.ps1`](scripts/Test-Catalog.ps1) | Script de validação sintática e checagem de IDs/URLs no Winget |
| [`README.md`](README.md) | Documentação oficial do projeto |

---

## 🧪 Validação Local do Catálogo

Para verificar a sintaxe dos scripts e validar todos os IDs e links do catálogo via Winget:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\Test-Catalog.ps1
```

---

## 👨‍💻 Autor & Créditos

Desenvolvido com dedicação por **[Glaycon Oliveira](https://glaycon.github.io)**.

- 🌐 Website: [glaycon.github.io](https://glaycon.github.io)
- 📜 Licença: [MIT License](LICENSE)
