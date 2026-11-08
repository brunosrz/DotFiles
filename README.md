# dotfiles

Estes são meus dotfiles pessoais para Linux. Eles instalam o ambiente que uso
no dia a dia e refletem minhas preferências.

Este repositório tem como alvo somente o Linux.

O instalador oferece suporte a Ubuntu/Pop!_OS, Debian, Fedora (incluindo Fedora
Asahi Remix), Arch/Omarchy, Alpine e LFS. Ele rejeita sistemas baseados em
OSTree e distribuições desconhecidas. GitDesktop é instalado pelo `.deb` oficial
em sistemas APT x64. Zen Browser fica para instalação manual. Mission Center,
CopyQ, Godot Engine e Minecraft Launcher são instalados pelo Flathub. Godot e
Minecraft ficam disponíveis pelos comandos `godot` e `minecraft`. Ghostty é instalado pelo pacote nativo quando
disponível; no Pop!_OS/Ubuntu 24.04 ou 26.04, usa o instalador de `.deb`
compatível. O OpenJDK 21 também é instalado e priorizado no `PATH` do Zsh.
Prettier, Claude Code e OmniRoute são instalados globalmente pelo Bun; o CLI do
OmniRoute é `omniroute`.
As seleções de pacotes estão em [`config/packages.list`](config/packages.list)
e se aplicam às distribuições Linux compatíveis. Os IDs das distribuições e os
gerenciadores de pacotes estão em
[`config/install-platforms.list`](config/install-platforms.list); incluir outra
distro que use um gerenciador já suportado não exige uma nova ramificação no
código de detecção.

Até agora, não encontramos grandes problemas. Isso não garante que o instalador
funcione na sua máquina.

Antes de executar qualquer coisa, abra `install.sh` e confira o que ele faz. O
script instala pacotes e configura o shell, Ghostty, Git, tmux, GitDesktop,
Mission Center, CopyQ, Godot, Minecraft Java Edition, OpenJDK 21 e OmniRoute.
CopyQ mantém um histórico pesquisável da área de transferência; os atalhos
globais podem depender do ambiente gráfico. Faça login no launcher com sua
conta Microsoft depois da instalação. As extensões do VS Code aparecem apenas
como recomendações em
`.vscode/extensions.json`; o instalador não as instala.
As configurações pessoais dos hosts são gerenciadas separadamente pelo script
`scripts/synchosts`. Os destinos existentes são movidos para uma pasta com data
e hora em `~/.dotfiles-backups/`, mas mantenha também seu próprio backup.

Instale o Git antes. No Alpine, instale também o Bash, configure `doas` ou sudo
para seu usuário normal e habilite os repositórios `main` e `community` da
versão. No LFS, instale Flatpak antes de executar o instalador.
Para um **clone novo** (`~/dotfiles` ainda não pode existir), execute:

```bash
git clone https://github.com/brunosrz/dotfiles.git ~/dotfiles
cd ~/dotfiles
./install.sh
```

O repositório precisa ficar em `~/dotfiles`. Se você já o clonou, **não faça
outro clone**: use `cd ~/dotfiles && ./install.sh`. Execute o instalador com seu
usuário normal, **não** com `sudo ./install.sh`; ele solicita privilégios apenas
para operações individuais do sistema. Abra um novo shell de login ao final.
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
