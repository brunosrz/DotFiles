# Min Symbols para Arch Linux

Um conjunto de tema para Arch Linux que combina a paleta escura Min com os
ícones de arquivos Symbols. A instalação base é independente do compositor:
configura o tema de ícones Freedesktop, preferências escuras de GTK e o esquema
de cores/ícones KDE. Quando Niri e Noctalia estão instalados, configura também
a paleta MinDark e as preferências próprias do Noctalia.

## Instalação independente

No Arch Linux, rode este instalador como seu usuário:

```sh
cd themes/min-symbols
./install.sh
```

O instalador copia os ativos e aplica os ajustes genéricos para KDE/Qt, GTK,
GNOME, Xfce e Ghostty disponíveis na sessão. O fallback de ícones Breeze é
instalado pelo Pacman se ainda não estiver presente. Se Niri e Noctalia estiverem
instalados, o instalador também configura a paleta e as preferências específicas
do Noctalia. Você pode usar `./install.sh --link` para manter as configurações
ligadas ao checkout atual.

## Instalação pelo DotFiles

O instalador principal chama este instalador em modo `--link`, seleciona o tema
como padrão no Arch e preserva os arquivos existentes em
`~/.dotfiles-backups/`. Antes de substituir cada arquivo, cria também um backup
`.bak` no destino.

O tema de ícones fica em `~/.local/share/icons/Symbols`. KDE/Qt (incluindo
Dolphin) seleciona `Symbols` e `MinDark` por `kdeglobals`; GTK3 e GTK4 leem o
nome do tema de ícones nos seus `settings.ini`. Os ícones de aplicativos e os
tipos de arquivo sem equivalente Symbols são herdados do Breeze e do hicolor.
Abra novamente o Dolphin ou encerre e inicie a sessão para os aplicativos
relerem as preferências.

## Adaptação de Symbols

O tema original do VS Code contém SVGs e associações por extensão, nome exato,
linguagem e nome de pasta. Este pacote conserva os SVGs e o mapa original e
gera um tema Freedesktop com ícones MIME a partir do `globs2` do sistema:

```sh
python3 themes/min-symbols/symbols/build_theme.py
```

O gerador cria links relativos para os SVGs locais e não substitui arquivos ou
links existentes. A especificação Freedesktop seleciona principalmente por
tipo MIME, então associações exclusivas como `package.json` e ícones de pastas
nomeadas do VS Code não podem ser reproduzidos exatamente sem alterar a base
MIME do sistema. O ícone de pasta genérico Symbols é aplicado; os ícones que o
tema não fornece continuam vindo dos temas herdados.

## Organização

- `min/`: paleta escura, arquivo de cores KDE e tema Ghostty derivados de Min.
- `symbols/`: ativos e mapa do VS Code, licença Symbols e saída Freedesktop.
- `arch/`: preferências genéricas de KDE/Qt e GTK para Arch.
- `niri-noctalia/`: configurações que só fazem sentido na sessão Niri/Noctalia.

## Créditos e licenças

- **Min Theme**, por Miguel Solorio: [repositório original](https://github.com/miguelsolorio/min-theme), licença MIT. A paleta MinDark, cores KDE e cores Ghostty são adaptações para os formatos nativos desses programas.
- **Symbols**, por Miguel Solorio: [repositório original](https://github.com/miguelsolorio/vscode-symbols), licença MIT. Os SVGs são distribuídos em `symbols/source/icons`; o mapa original fica em `symbols/source/symbol-icon-theme.json`. A saída Linux converte as associações para o tema Freedesktop.

As licenças MIT originais estão incluídas nesta pasta (`LICENSE`,
`min/LICENSE` e `symbols/LICENSE`). O gerador e as configurações de adaptação
também são distribuídos sob MIT.
