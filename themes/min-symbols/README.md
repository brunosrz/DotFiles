# Min Symbols para Arch Linux

Um conjunto de tema para Arch Linux que combina a paleta escura Min com os
ícones de arquivos Symbols. A instalação base é independente do compositor:
configura o tema de ícones Freedesktop e preferências escuras. Quando Noctalia
está instalado, a paleta MinDark passa a ser a fonte das cores e seus templates
geram os temas de GTK, Qt/KDE e Ghostty. O template Niri é habilitado apenas
quando Niri também está instalado.

## Instalação independente

No Arch Linux, rode este instalador como seu usuário:

```sh
cd themes/min-symbols
./install.sh
```

O instalador copia os ativos e aplica os ajustes genéricos para GTK, GNOME,
Xfce e Ghostty disponíveis na sessão. O fallback de ícones Breeze é instalado
pelo Pacman se ainda não estiver presente. Se Noctalia estiver instalado, ele
ativa os templates oficiais `gtk3`, `gtk4`, `kcolorscheme`, `qt` e `ghostty`;
com Niri instalado, ativa também `niri`. A lista é gravada em
`~/.config/noctalia/min-symbols.toml` e reconciliada com o estado salvo em
`~/.local/state/noctalia/settings.toml`, com backup `.bak` antes de alterações.
Noctalia 5.6 ou posterior fornece esses templates. Rode
`noctalia msg templates-apply` para reaplicar a paleta atual; o instalador
principal faz isso quando a sessão Noctalia está ativa.
O Ghostty começa pelo tema local `min-dark`, sempre disponível. Depois que o
template Ghostty do Noctalia gera `themes/noctalia`, o próprio template ativa a
versão dinâmica. Assim a configuração não referencia um arquivo ainda ausente.

Para o Dolphin e outros aplicativos KDE/Qt no Niri, o instalador principal
instala `qt6ct-kde` pelo Yay e define `QT_QPA_PLATFORMTHEME=qt6ct`. Para o
Dolphin, o qt6ct seleciona o esquema `noctalia (KColorScheme)` gerado em
`~/.local/share/color-schemes/noctalia.colors`; a paleta Qt comum em
`~/.config/qt6ct/colors/noctalia.conf` não fornece o esquema KDE necessário
para as cores da lista de arquivos. O instalador também mantém a escolha de
esquema por janela do Dolphin sincronizada com a paleta Noctalia global. O
estilo Fusion evita depender do pacote
`breeze` e seus componentes adicionais.

## Instalação pelo DotFiles

O instalador principal chama este instalador em modo `--link`, seleciona o tema
como padrão no Arch e preserva os arquivos existentes em
`~/.dotfiles-backups/`. Antes de substituir cada arquivo, cria também um backup
`.bak` no destino.

O tema de ícones fica em `~/.local/share/icons/Symbols`. KDE/Qt (incluindo
Dolphin) seleciona `Symbols` e o esquema dinâmico `noctalia`; GTK3 e GTK4 leem
o tema de ícones nos seus `settings.ini`. Os ícones de aplicativos e os tipos
de arquivo sem equivalente Symbols são herdados do Breeze e do hicolor. Abra
novamente os aplicativos GTK/Qt depois da primeira instalação para que releiam
as preferências.

## Adaptação de Symbols

O tema original do VS Code contém SVGs e associações por extensão, nome exato,
linguagem e nome de pasta. Este pacote conserva os SVGs e o mapa original e
gera um tema Freedesktop com ícones MIME a partir do `globs2` do sistema:

```sh
python3 themes/min-symbols/symbols/build_theme.py
```

O gerador copia os SVGs para o tema Freedesktop em vez de usar links
simbólicos. Isso mantém os ícones legíveis em sistemas de arquivos como NTFS,
onde o Git pode materializar links como texto quando `core.symlinks=false`. O
gerador corrige esses marcadores de link conhecidos e preserva outros arquivos
modificados. A especificação Freedesktop seleciona principalmente por tipo
MIME, então associações exclusivas como `package.json` e ícones de pastas
nomeadas do VS Code não podem ser reproduzidos exatamente sem alterar a base
MIME do sistema. O ícone de pasta genérico Symbols é aplicado; os ícones que o
tema não fornece continuam vindo dos temas herdados.

## Organização

- `min/`: paleta Noctalia MinDark e tema Ghostty de fallback.
- `assets/vectora-hummingbird.svg`: recorte do beija-flor do ícone oficial do
  Vectora, sem o círculo de fundo.
- `assets/vectora-hummingbird.txt`: renderização em blocos coloridos e com
  fundo transparente para o splash do Zsh.
- `symbols/`: ativos e mapa do VS Code, licença Symbols e saída Freedesktop.
- `arch/`: preferências genéricas de KDE/Qt e GTK para Arch.
- `niri-noctalia/`: seleção de templates com suporte específico a Niri.

## Créditos e licenças

- **Min Theme**, por Miguel Solorio: [repositório original](https://github.com/miguelsolorio/min-theme), licença MIT. A paleta MinDark, cores KDE e cores Ghostty são adaptações para os formatos nativos desses programas.
- **Symbols**, por Miguel Solorio: [repositório original](https://github.com/miguelsolorio/vscode-symbols), licença MIT. Os SVGs são distribuídos em `symbols/source/icons`; o mapa original fica em `symbols/source/symbol-icon-theme.json`. A saída Linux converte as associações para o tema Freedesktop.

As licenças MIT originais estão incluídas nesta pasta (`LICENSE`,
`min/LICENSE` e `symbols/LICENSE`). O gerador e as configurações de adaptação
também são distribuídos sob MIT.
