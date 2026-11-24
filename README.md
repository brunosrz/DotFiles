# dotfiles

Estes são meus dotfiles pessoais para Linux. Eles instalam o ambiente que uso
no dia a dia e refletem minhas preferências.

Este repositório tem como alvo somente o Linux.

O instalador oferece suporte a Ubuntu/Pop!_OS, Debian, Fedora (incluindo Fedora
Asahi Remix), Arch/Omarchy, NixOS, Alpine e LFS. Ele rejeita sistemas baseados
em OSTree e distribuições desconhecidas. Em Arch usa pacman sem executar uma
atualização parcial do sistema. Em NixOS, instala pacotes de usuário com
`nix profile`; serviços, Flatpak e seleção de shell continuam definidos pela
configuração declarativa do NixOS. No Arch, a primeira etapa instala e configura
Niri, Noctalia Shell e Noctalia Greeter pelos pacotes oficiais do Pacman,
portais Wayland, rede, Bluetooth, áudio, bateria, perfis de energia e os
aplicativos essenciais. O instalador configura o Noctalia Greeter como tela de
login padrão e desativa o display manager anterior para o próximo boot sem
encerrar a sessão gráfica atual; configurações anteriores de greetd recebem
backup. No Niri, tocar Super abre a busca do Noctalia; Super+1 inicia Dolphin,
Super+2 o navegador Zen, Super+3 VS Code, Super+4 ChatGPT, Super+5 GitDesktop,
Super+6 Ghostty e Super+7 Mission Center. Ctrl+Shift+Tab também inicia o
Mission Center. A captura
de Super sozinho usa keyd e mantém Super como modificador quando combinado com
outra tecla. Super+Space alterna o modo de foco do Niri: a coluna ativa fica
com 3/5 da tela e todas as demais colunas ficam com 2/5; desligar o modo
restaura as colunas para metade. O Niri anima as mudanças entre larguras
predefinidas de 40%, 50% e
60%; uma largura personalizada inicial é normalizada na primeira aplicação.
Super+Space também mostra no OSD do Noctalia se o modo está ativo ou se voltou
ao meio a meio. Mudanças rápidas de foco são agrupadas por 180 ms; a coluna que
perdeu o foco anima para 2/5 em 180 ms, aguarda 140 ms e então a nova coluna
ativa cresce para 3/5 também em 180 ms. O Niri não permite ajustar a duração por
ação, então as duas mudanças usam a animação nativa, sem recarregar a
configuração durante a troca. A rolagem horizontal usa 140 ms.
Ao desligar o modo, as colunas voltam ao meio a meio em sequência e o foco
retorna à janela ativa antes da troca.
Dolphin é o handler XDG para pastas e o portal KDE abre os
seletores de arquivo do Niri; `xdg-terminal-exec` e `$TERMINAL` apontam para
Ghostty. VS Code recebe os MIME types de texto e código, incluindo extensões
JavaScript modernas como `.mjs`, sem tratar conteúdo de vídeo como código.
No Arch, o launcher do Ghostty ativa suporte a teclas mortas do GTK no Wayland,
sem alterar o método de entrada dos demais aplicativos.
Yay é construído pelo usuário normal a partir do AUR e usado para
instalar o VS Code oficial; se o AUR for pulado ou Yay não estiver disponível,
o instalador tenta o Flatpak do VS Code.
Em todas as distros, Git, VLC, unzip e apps prioritários entram antes das
toolchains Node e Python. Depois delas, o instalador prepara GitHub CLI,
GitDesktop, Ghostty, Zsh, tmux e seus arquivos de configuração. Git permanece
entre os pré-requisitos de bootstrap. GitDesktop é
instalado pelo `.deb` oficial em sistemas APT x64, pelo RPM oficial no Fedora e
pelo AppImage oficial em Arch e NixOS. Zen Browser fica para instalação manual.
Mission Center, CopyQ e Dolphin são instalados pelo Flathub na etapa prioritária;
VLC é instalado pelo gerenciador nativo de pacotes. Gear Lever, Podman Desktop,
Warehouse, Flatseal, Obsidian, Chrome, Minecraft Launcher e OBS também
são instalados pelo Flathub. Se os aplicativos ArtCraft não estiverem
instalados nativamente, o instalador usa o repositório Flatpak oficial do
ArtCraft e instala seu launcher.
RustDesk é instalado pelo pacote oficial mais recente e seu serviço fica
habilitado para iniciar com o sistema nas distros com systemd suportadas; no
NixOS, o pacote fica no perfil e os serviços devem ser declarados. Tailscale é
instalado por pacote nativo no Arch/NixOS e pelo instalador oficial nas distros
APT/DNF. O cliente OpenSSH é instalado e o servidor é ativado para conexões
privadas onde o sistema permite; no NixOS, declare o serviço. O
instalador não autentica o computador na sua conta Tailscale nem define senha
do RustDesk: execute `sudo tailscale up` e configure uma senha permanente no
RustDesk após a instalação. No Android, use Tailscale junto do ConnectBot para
SSH; no iOS, use Tailscale junto do Termius.
Para preparar SSH com uma chave do celular, execute
`bash ~/dotfiles/scripts/setup-ssh-tailscale`; o assistente instala o que faltar,
habilita os serviços e adiciona a chave pública em `~/.ssh/authorized_keys`.
Para usar o teclado do Android como teclado do PC, instale
[Bluetooth Keyboard & Mouse (Appground IO)](https://play.google.com/store/apps/details?id=io.appground.blek)
no celular. O aplicativo usa Bluetooth HID e não precisa de um servidor extra
no computador. O dotfiles instala e habilita BlueZ no Linux; pareie o celular
com o Pop!_OS nas configurações de Bluetooth e conecte ao PC pelo aplicativo.
O instalador também inclui o gerenciador Blueman e inicia seu applet na bandeja
da sessão para parear e administrar dispositivos Bluetooth graficamente.
LinuxToys e WinBoat usam os `.deb` mais recentes em sistemas APT x64 e os
pacotes comunitários AUR em Arch x64. WinBoat requer virtualização KVM
habilitada; o instalador inclui Podman, Podman Compose e FreeRDP 3. Ghostty é
instalado pelo pacote nativo quando disponível; no Pop!_OS/Ubuntu 24.04 ou
26.04, usa o instalador de `.deb` compatível.
pnpm, Prettier, Claude Code, OmniRoute, Wrangler (Cloudflare Workers) e Vercel
CLI são instalados globalmente pelo Bun; o CLI do OmniRoute é `omniroute`.
Claude Desktop (beta) é instalado pelo repositório APT oficial em Pop!_OS e
Ubuntu x86-64/ARM64, com verificação da chave de assinatura; em Arch, o
instalador usa o pacote comunitário AUR que reempacota o build Linux oficial.
ChatGPT Desktop (que reúne ChatGPT e Codex no Linux) também usa pacote AUR em
Arch. Onboard vem do repositório oficial do Arch e wvkbd do AUR. O instalador
não instala Vectora em nenhuma distribuição; se já estiver instalado, apenas
ajusta o launcher do app para o Wayland.
Depois da suíte Python, o instalador instala a versão estável mais recente do Go
quando ainda não estiver presente, configura Rust stable pelo rustup com
rustfmt, Clippy, rust-analyzer e rust-src, e instala Gitleaks globalmente com
Go. Os binários ficam em diretórios do usuário incluídos no PATH.
Em sessões gráficas, também habilita o OmniRoute para iniciar no login em modo
bandeja, usando o comando de autostart próprio do projeto.
As seleções de pacotes estão em [`config/packages.list`](config/packages.list)
e se aplicam às distribuições Linux compatíveis. Os IDs das distribuições e os
gerenciadores de pacotes estão em
[`config/install-platforms.list`](config/install-platforms.list); incluir outra
distro que use um gerenciador já suportado não exige uma nova ramificação no
código de detecção. No Arch, o instalador inclui `libxcrypt-compat`, necessário
para o FPM do electron-builder encontrar `libcrypt.so.1` ao gerar o pacote `.deb`
do Vectora.

No Pop!_OS atual, a seleção de aplicativos abrange os Flatpaks Chrome, Minecraft
Launcher, OBS, Mission Center, CopyQ, Gear Lever, Podman Desktop, Warehouse,
Flatseal, Obsidian e Dolphin, além do applet COSMIC de status. Entre os apps
nativos já presentes nesta máquina estão VS Code, Firefox, Claude Desktop,
GitDesktop, Ghostty, LinuxToys, RustDesk, Vectora instalado separadamente,
ChatGPT/Codex, ArtCraft Launcher e seus apps FigCraft, GridCraft, PDFCraft e
WordCraft, LibreOffice, VLC e Steam. O instalador automatiza os formatos
publicados e compatíveis com cada distribuição; apps sem build, pacote
comunitário ou formato portátil compatível continuam manuais.

Até agora, não encontramos grandes problemas. Isso não garante que o instalador
funcione na sua máquina.

Antes de executar qualquer coisa, abra `install.sh` e confira o que ele faz. O
script instala pacotes e configura o shell, Git, GitHub CLI (`gh`), Ghostty,
tmux, GitDesktop, Dolphin, Mission Center, CopyQ, Gear Lever, Podman Desktop,
Warehouse, Flatseal, Obsidian, VLC, teclado virtual Onboard, LinuxToys, WinBoat e
OmniRoute, RustDesk, Tailscale e os clientes/servidores OpenSSH. No Pop!_OS/Ubuntu também instala
Onboard e wvkbd como teclados virtuais. O wvkbd é voltado a sessões Wayland
baseadas em wlroots; Onboard continua disponível como alternativa.
CopyQ mantém um histórico pesquisável da área de transferência; os atalhos
globais podem depender do ambiente gráfico. O VS Code é instalado pelo AUR no
Arch, ou pelo Flathub quando não há uma versão nativa nas outras distros; suas
extensões aparecem como recomendações em `.vscode/extensions.json`. O instalador
define o editor como padrão para texto e código e VLC como padrão para imagens,
áudio e vídeo na etapa prioritária, repetindo as associações no fim para
reconhecer aplicativos opcionais.
No Pop!_OS/Ubuntu, Onboard aparece no menu como “Teclado Virtual”; o mesmo
atalho mostra ou oculta o teclado. Ele acompanha o layout ativo do sistema; para
ABNT2, selecione “Português (Brasil)” nas configurações de teclado do COSMIC.
No COSMIC, o compositor pode limitar o redimensionamento da janela do Onboard.
O serviço do RustDesk fica disponível antes do login, mas controlar a tela de
login exige suporte X11; o acesso à tela de login via Wayland não é suportado
pelo RustDesk atualmente. O instalador não troca o display manager nem a sessão
gráfica automaticamente.
As configurações pessoais dos hosts são gerenciadas separadamente pelo script
`scripts/synchosts`. Os destinos existentes são movidos para uma pasta com data
e hora em `~/.dotfiles-backups/`, mas mantenha também seu próprio backup.
Os atalhos `to_externo_*` das pastas no SSD e `to_*` das pastas na Área de
Trabalho são gerados sob demanda, fora do `install.sh`: monte o SSD em
`/mnt/externo` e execute `refresh_repo_aliases` no Zsh. O comando confirma o
UUID do volume, atualiza `~/.aliases` e carrega os atalhos na sessão atual. O
script exige que o volume esteja montado em `/mnt/externo`; monte-o com `mount`
ou configure esse ponto em `/etc/fstab`.

No Arch, o instalador aplica o tema `Min Symbols`: paleta Min Dark, ícones
Symbols no formato Freedesktop, e ajustes genéricos para KDE/Qt e GTK. As
preferências específicas de Noctalia só são aplicadas quando Niri e Noctalia
estão instalados. Fontes, créditos, licenças e instruções estão em
[`themes/min-symbols`](themes/min-symbols/README.md).

Os hooks de contribuição são configurados na raiz. Instale as dependências de
desenvolvimento e ative o hook local com `uv sync --locked --group dev` e
`uv run --locked pre-commit install`. O pre-commit verifica os arquivos staged;
Prettier e SVGO formatam Markdown/configurações e SVGs automaticamente.

Instale o Git antes. No Alpine, instale também o Bash, configure `doas` ou sudo
para seu usuário normal e habilite os repositórios `main` e `community` da
versão. No LFS, instale Flatpak antes de executar o instalador.
No NixOS, o usuário precisa ter o Nix disponível e, para instalar os apps
Flatpak, executar AppImages e usar os serviços configurados pelo dotfiles,
habilitar `services.flatpak.enable`, `xdg.portal.enable`,
`services.openssh.enable`, `services.tailscale.enable`,
`hardware.bluetooth.enable`, `services.blueman.enable`,
`virtualisation.podman.enable`, `programs.appimage.enable` e
`programs.appimage.binfmt = true` em sua configuração declarativa e reconstruir
o sistema antes de executar `install.sh`. Para usar Zsh como shell de login,
defina também `programs.zsh.enable = true` e
`users.users.<usuário>.shell = pkgs.zsh` para a conta correta. O instalador não
edita `configuration.nix` nem executa `nixos-rebuild`.
O instalador inclui os perfis Nix em `XDG_DATA_DIRS`; os apps novos devem
aparecer no menu depois de sair e entrar na sessão gráfica.
O instalador mantém o checkout usado para configurar o sistema em `~/dotfiles`.
Se for iniciado de outro local, copia o repositório para esse caminho e usa a
cópia da home para criar os links e configurar o shell. Se `~/dotfiles` já
existir, ele preserva a pasta em `~/.dotfiles-backups/` antes de substituí-la.
Arquivos `.venv` e `.env*` não são copiados.
Depois de instalar o GitHub CLI, o instalador procura `GH_TOKEN` ou
`GITHUB_TOKEN` no `.env` do checkout de origem e tenta autenticar com `gh auth
login`. Ele não mostra o token; falhas de autenticação não interrompem a
instalação.

Para um **clone novo**, execute:

```bash
git clone https://github.com/brunosrz/dotfiles.git ~/dotfiles
cd ~/dotfiles
./install.sh
```

Se você já clonou, pode executar `./install.sh` de dentro do checkout atual; o
instalador copia o repositório para `~/dotfiles` automaticamente. Execute-o com
seu usuário normal, **não** com `sudo ./install.sh`; ele solicita privilégios
apenas para operações individuais do sistema. Abra um novo shell de login ao
final.
Em uma máquina nova com clone via SSH, confira primeiro a chave SSH do GitHub ou
use um endereço público HTTPS.

Falhas na configuração do Python preservam o erro original e não interrompem as
etapas independentes. O instalador ignora o restante da configuração e as
verificações do Python, registra a operação que falhou e seu código de saída e
termina com erro. Isso significa que a instalação ficou incompleta. Outras
falhas interrompem o instalador imediatamente. Corrija a causa antes de tentar
novamente; o script não desfaz as alterações automaticamente.

As etapas demoradas do instalador são controláveis por `scripts/dotjob`. Em
outro terminal, use `scripts/dotjob status` para ver a etapa ativa e
`scripts/dotjob skip` para interrompê-la e continuar. Se o instalador estiver
rodando no mesmo ambiente desta conversa, você também pode enviar `skip` no chat
para que o agente acione o controlador. Um item pulado pode deixar dependências
ausentes; o instalador informa as etapas que não concluiu.

O instalador também ativa as verificações de pre-commit deste checkout, a menos
que precise preservar uma configuração de hooks existente. Um clone simples não
ativa os hooks do Git. Em uma instalação existente, execute
`./scripts/setup_git_hooks` depois de atualizar, sem rodar o instalador de novo.
Use `commit --help` e `commit --check` para o fluxo rápido.

**⚠️ Esta instalação substituirá suas configurações. Você foi avisado. Tamo
junto.**

## 😈 Você só vive uma vez (YOLO)

Se estiver se sentindo com sorte, pode apostar:

`OM_INSTALL_ASSUME_YES=1` ativa o modo sem interação, mas não oculta logs nem
erros. Ele pula as confirmações e as perguntas sobre identidade Git, ativa o
modo não interativo do Homebrew, desativa perguntas de credenciais do Git e fecha
a entrada padrão dos instaladores filhos. Chamadas diretas ao `sudo` usam `-n`:
se a autorização não existir, o comando falha em vez de esperar por uma senha.
No Alpine, o instalador prefere `doas` e também usa `doas -n` no modo sem
interação; os exemplos com sudo abaixo são para sistemas que usam sudo, não
doas. Prepare o acesso privilegiado adequado antes. Em uma execução local,
`sudo -v` pode autenticar previamente, mas a autorização em cache pode expirar
durante uma instalação longa. Comandos de terceiros que exijam interação podem
falhar nesse modo. Esta opção não concede privilégios.

### Terminal local: autentique uma vez e pule as confirmações do instalador

**Somente na primeira instalação:** clone para o destino indicado,
independentemente da pasta em que seu terminal estiver. `sudo -v` solicitará sua
senha antes de o instalador desativar as perguntas.

```bash
# 🚨 PERIGOSO (falando sério)
git clone https://github.com/brunosrz/dotfiles.git ~/dotfiles &&
  cd ~/dotfiles &&
  sudo -v &&
  OM_INSTALL_ASSUME_YES=1 ./install.sh
```

**Já clonou?** Use este comando para não criar um clone aninhado:

```bash
cd ~/dotfiles && sudo -v && OM_INSTALL_ASSUME_YES=1 ./install.sh
```

Se aparecer `sudo: a password is required`, a autorização está ausente ou
expirou. Em um terminal local, autentique novamente com `sudo -v` e repita o
comando. Se a autorização continuar expirando, use o modo interativo normal:

```bash
cd ~/dotfiles && env -u OM_INSTALL_ASSUME_YES ./install.sh
```

### Automação totalmente sem interação

`sudo -v` é uma etapa interativa de preparação; não resolve a autorização de uma
tarefa sem alguém para digitar a senha. Configure previamente as permissões
sudo necessárias para o usuário da tarefa. No mesmo ambiente de execução,
`sudo -n true` verifica o acesso básico sem interação, mas não garante
permissão para todos os comandos necessários. Se faltar autorização, o processo
falha sem perguntar. Não execute o instalador inteiro como root para contornar
isso.

Se necessário, configure a identidade do Git separadamente em
`~/.gitconfig.local`.

As chances são meio a meio de dar tudo certo.

---

Feito com irritação, café e um pouco de carinho.
