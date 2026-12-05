# Termux local AI

Configuração para transformar um Android ARM64, como o Galaxy S21 FE, em um
servidor local de inferência acessível pelo Wi-Fi ou pelo Tailscale.

O instalador usa o Termux nativo e o `llama.cpp`; não instala Alpine, Arch ou
outro sistema via PRoot. Isso reduz o consumo de memória e evita uma camada
extra de tradução. O modelo inicial é o Qwen2.5 1.5B Instruct em GGUF Q4_K_M,
um tamanho adequado para começar com 8 GB de RAM compartilhada.

## Instalação no Termux

Copie o arquivo `install.sh` para o celular e execute:

```sh
chmod +x install.sh
./install.sh
```

O script cria `~/ai`, instala `llama.cpp`, baixa o modelo configurado e cria o
comando `ai`.

As configurações visuais ficam em `.termux/`. O arquivo `font.ttf` é opcional:
o instalador não inclui uma fonte binária no repositório; se você adicionar uma
fonte licenciada como `termux/.termux/font.ttf`, ela pode ser copiada para
`$HOME/.termux/font.ttf` sem alterar o restante da instalação.

```sh
ai start       # inicia o servidor
ai status      # mostra o estado e a URL
ai logs        # acompanha os logs
ai stop        # encerra o servidor
ai restart     # reinicia
ai config      # mostra a configuração
ai turbo       # inicia TurboQuant experimental na porta 8081
ai-turbo-build # compila o fork TurboQuant para Android ARM64
```

## TurboQuant e PolarQuant (experimental)

O `llama.cpp` oficial do Termux continua sendo o servidor estável. O alias
`ai-turbo-build` compila separadamente o fork `lune-turboquant`; depois, `ai
turbo` inicia `llama-server-turbo` com `--ctk turbo3 --ctv turbo3`, sem alterar o
servidor normal. O fork é experimental e pode exigir bastante armazenamento e
memória durante a compilação. PolarQuant/TurboQuant ainda não fazem parte do
`llama.cpp` oficial; mantenha o servidor padrão como fallback.

Por padrão, a API escuta na porta `8080` em todas as interfaces. Para o
notebook, use o IP Wi-Fi do celular ou o endereço Tailscale, por exemplo
`http://100.x.y.z:8080`.

O arquivo `~/ai/config/server.conf` permite trocar modelo, contexto, threads e
porta sem reinstalar. A chave da API é gerada localmente e não é versionada.

## tmux

O instalador também aplica `.tmux.conf`, usando Zsh, UTF-8, true color, mouse e
um prefixo `Ctrl-A`. Os atalhos principais são `Ctrl-A |` para dividir na
horizontal, `Ctrl-A -` para dividir na vertical e `Ctrl-A h/j/k/l` para navegar
entre painéis. O alias `tm` anexa à sessão `main` ou cria essa sessão.

