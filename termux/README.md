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
comando `ai`. A instalação é idempotente: backups das configurações existentes
ficam em `~/.termux-backups/` e a chave da API permanece apenas em
`~/ai/config/server.conf`.

Também instala automaticamente Zsh, ncurses/terminfo, tmux, OpenSSH, Tailscale
(quando já disponível), ferramentas de rede e monitoramento. O `TERM` é
normalizado para `xterm-256color`, evitando o erro `can't find terminfo
database` em sessões SSH vindas do Arch Linux.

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
ai turbo       # inicia TurboQuant experimental na porta 8080
ai-turbo-build # compila o fork TurboQuant para Android ARM64
ai-tmux       # abre TurboQuant + Laya (mesma porta 8080)
ai-laya       # inicia o Laya Server para decisões System One
ai-tmux --no-turbo # abre llama.cpp + Laya
ai-tmux --no-laya  # abre somente o motor escolhido
ai-tmux --no-turbo --no-laya # abre somente llama.cpp
ai-tmux --only-laya # abre somente o Laya, sem llama.cpp/TurboQuant
ai-monitor    # monitor contínuo de CPU, RAM, swap e temperatura
ai-config --help # presets de RAM, contexto, threads e lote
ai-help       # lista todos os aliases
img "prompt"  # gera imagem local (ver seção Imagem local)
img-build     # compila o stable-diffusion.cpp no aparelho
```

### Laya no Vectora (experimental)

O Laya é um provider de decisões tipadas, não um provider de chat. A instalação
oficial depende de PyTorch e não é disponibilizada automaticamente no Termux
Android ARM64; esta configuração fica preparada para quando houver um build
compatível ou quando o Laya for executado em outro host.

Depois de instalar e iniciar `ai-laya` em um host compatível, configure no Vectora o endpoint:

```text
http://100.115.214.83:8123/v1/systemone
```

Use como chave a variável `LAYA_API_KEY` de `~/ai/config/laya.conf`. O modelo
do provider deve ser `laya-mlx` ou `multilingual`, conforme o campo solicitado
pelo Vectora. A porta 8123 é exposta para o Tailscale; mantenha o firewall
restrito ao Tailscale, pois o servidor não deve ficar aberto na rede local.

Para aplicar perfis de memória sem editar arquivos manualmente:

```sh
# Perfil mínimo: aproximadamente 2 GiB de RAM livre
ai-config --preset min

# Perfil normal: aproximadamente 4 GiB de RAM livre (recomendado)
ai-config --preset normal

# Perfil extra: aproximadamente 6 GiB de RAM livre
ai-config --preset extra

# Recarregar o servidor com o novo perfil
ai restart
```

O comando correto é `ai-config` (com hífen), e não `ai config`. Para conferir
os valores aplicados sem exibir a chave da API:

```sh
ai-config --show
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

TurboQuant e llama.cpp são motores alternativos e usam a mesma porta `8080`;
nunca são iniciados juntos. Eles possuem logs separados em `~/ai/logs/server.log`
e `~/ai/logs/turbo.log`. O Laya fica na porta `8123`.

O arquivo `~/ai/config/server.conf` permite trocar modelo, contexto, threads e
porta sem reinstalar. A chave da API é gerada localmente e não é versionada.
O instalador não reduz automaticamente o contexto por causa da RAM disponível:
o `llama-server` usa exatamente os valores do preset escolhido. Se o perfil
exigir mais memória do que o Android consegue fornecer, o processo pode falhar
ou ser encerrado pelo sistema; nesse caso, escolha manualmente um preset menor.

O servidor não define alias fixo para o modelo. `ai-select-model` altera o
caminho do GGUF em `server.conf`; após reiniciar, o llama.cpp publica o ID de
roteamento em `/v1/models`. A Vectora consulta também `/props` para exibir o
nome do arquivo carregado, sem confundir um alias antigo com a identidade do
modelo. O ID de `/v1/models` continua sendo usado nas requisições para que o
servidor as roteie corretamente.

## Imagem local (stable-diffusion.cpp)

Geração de imagem no próprio aparelho, sem filtro e sem custo por imagem,
seguindo o mesmo padrão do `llama.cpp`: motor em C/C++ sobre ggml
([stable-diffusion.cpp](https://github.com/leejet/stable-diffusion.cpp)),
modelo quantizado em GGUF e comando próprio (`img`, irmão do `ai`).
O modelo Q8_0 (~1,7 GiB) e o LCM-LoRA (~128 MiB, só para o rascunho
`--fast`) são baixados por padrão; use `--no-image` para pular.
**Qualidade manda:** o padrão do `img` é o caminho de qualidade;
velocidade é secundária.

```sh
./install.sh            # baixa o modelo e cria ~/ai/config/image.conf
img-build              # compila o sd.cpp no aparelho (uma vez; demora)
img status             # confere binário, modelo e padrões
img "1girl, long red hair, smile, masterpiece, best quality"   # qualidade (padrão)
img "prompt" --size 512x768 --steps 15 --seed 42               # retrato, mais detalhe/tempo
img --fast "1girl, long red hair, smile"                       # rascunho rápido, qualidade menor
img help               # todas as opções
```

O modelo padrão é o **Anything V5** (checkpoint anime SD 1.5
NSFW-capable, origem no Civitai) quantizado em GGUF **Q8_0** (1684 MiB;
o Q5_0 tem 1544 MiB e o Q4_0, 1498 MiB — quantização menor economiza
pouca RAM porque VAE e condicionador não são quantizados, e a troca
custou qualidade na medição abaixo, então o padrão voltou ao Q8_0),
baixado do
Hugging Face (`genai-archive/anything-v5-gguf`). Dá para trocar com
`IMAGE_MODEL_REPO`/`IMAGE_MODEL_FILE`/`IMAGE_MODEL_URL` antes do
instalador, ou apontar outro checkpoint em `~/ai/config/image.conf`
(`IMAGE_MODEL`) e nos padrões de tamanho, passos, CFG, sampler e prompt
negativo. As imagens saem em `~/ai/images/` com data e seed no nome e são copiadas para `~/storage/pictures/TermuxAI/`, para aparecerem na galeria (requer `termux-setup-storage` feito uma vez).
Uso pessoal adulto: sem provedor no meio, quem decide o conteúdo é o
checkpoint carregado.

Expectativas honestas no S21 FE (Exynos, CPU/NEON):

- **Medições reais (2026-12-20, S21 FE, 512×512):**
  - Modo normal original (Q8_0, 20 passos `euler_a`, CFG 7, tile VAE
    256 px): **2852 s (~47 min)** — 2194 s de sampling e 656 s de
    decode do VAE em 9 tiles. Qualidade aprovada.
  - Preset `--fast` (Q5_0 + LCM-LoRA, 6 passos, CFG 1, tile 512 px):
    **382 s (~6,4 min)** — 253 s de sampling e 127 s de VAE em 1 tile.
    Qualidade reprovada: véu magenta, multi-personagem colapsando em
    clones. Rápido, mas não é o caminho recomendado.
- **Padrão atual (qualidade):** Q8_0, 512×512, **12 passos
  `dpm++2m` com scheduler `karras`**, CFG 7, tile do VAE de 512 px.
  O `dpm++2m` converge em menos passos que o `euler_a` sem perder
  detalhe, e o tile de 512 px corta ~9 min do decode sem custo de
  qualidade (656 s → ~127 s medidos). **Estimativa** pela aritmética
  das medições: sampling ~12 × 110 s + VAE ~127 s ≈ **24 min** —
  estimativa, não promessa; RAM livre (fechar apps antes) muda o
  `s/it`. Se a qualidade ficar abaixo da medição original, suba para
  `--steps 15` (~30 min estimados) ou `--steps 20` (~39 min
  estimados); para retrato, `--size 512x768` custa ~1,5× o tempo.
  Não há preset `--quality` separado porque o padrão já é qualidade.
- **Rascunho (`img --fast`):** LCM-LoRA SD 1.5
  (`latent-consistency/lcm-lora-sdv1-5`, OpenRAIL++, em
  `~/ai/models/loras/`), 512×512, 6 passos, CFG 1, sampler e
  scheduler `lcm`. Serve para caçar composição/seed em ~6 min, com
  perda visível de qualidade; achou uma seed boa, repita no modo
  normal. Opções depois do `--fast` sobrescrevem o preset
  (ex.: `img --fast "prompt" --steps 8 --cfg 1.5`). `--vae-tile 256`
  volta ao tile pequeno se o Android matar o processo por RAM.
- **Prompt (SD 1.5):** tags curtas e diretas funcionam melhor que
  frase longa; **um personagem por vez** (multi-personagem colapsa);
  fundo explícito sempre (`bedroom, bed, window, night`), senão o
  modelo preenche com névoa colorida. O negativo padrão já cobre
  anatomia/mãos/qualidade; para o véu rosa do `--fast`, acrescente
  `--negative "pink tint, monochrome, blurry, bad anatomy, bad hands, worst quality"`.
- **Qualidade:** SD 1.5 de 2023 — anatomia e mãos às vezes tortas,
  bem abaixo de SDXL/Illustrious, que não cabe com folga nos 8 GB.
- **RAM:** antes de gerar, o `img` para o llama-server/TurboQuant se
  estiver rodando (mesma exclusão mútua da porta 8080), porque os dois
  não cabem juntos com conforto. Reinicie com `ai start` depois.
  `--keep-ai` pula essa parada por sua conta e risco.
- **Bateria e calor:** geração contínua esquenta e drena; prefira
  gerar ligado na tomada e em lotes pequenos.
- **Vulkan:** experimental e ainda **não medido** neste aparelho.
  Para testar: `IMG_VULKAN=1 img-build`, depois uma imagem pequena
  (`img --fast "prompt" --seed 42`) e compare o `s/it` do log com o
  da CPU; no log, procure menção a Vulkan/Mali na inicialização do
  backend — sem ela, caiu para CPU. Se o build ou a geração falhar,
  ou ficar mais lento, `img-build` sem a variável volta ao caminho
  garantido de CPU. Não vire padrão sem essa medição.
- **Threads:** padrão 4 (Exynos 2100 é 1+3+4; os núcleos pequenos
  tendem a atrasar o conjunto). Sem medição no aparelho, não há
  ganho afirmado: teste `--threads 3`, `4` e `8` no benchmark.

Roteiro de benchmark (mesmo prompt e seed, anote `sample completed`,
`vae_decode completed` e o total de cada um):

```sh
cd ~/DotFiles && git pull && cd termux && ./install.sh
img status   # confere Q8_0, 512x512, 12 passos, dpm++2m/karras
img "1girl, long red hair, smile, masterpiece, best quality" --seed 42
# se a qualidade não igualar a da primeira imagem:
img "1girl, long red hair, smile, masterpiece, best quality" --seed 42 --steps 15
```

Reporte de volta: `s/it`, tempo de sampling, do VAE e total, e a
impressão de qualidade comparada à primeira imagem (a dos 47 min).
Com isso o padrão de passos é ajustado com número real, não chute.

O `img-build` também copia o `sd-server` para `~/ai/bin/` quando o
build o gera. Servir imagem para o notebook via Tailscale fica como
próximo passo: a API do servidor ainda não foi validada neste aparelho,
então por enquanto o caminho suportado é o CLI (`img`).

## tmux

O instalador também aplica `.tmux.conf`, usando Zsh, UTF-8, true color, mouse e
um prefixo `Ctrl-A`. Os atalhos principais são `Ctrl-A |` para dividir na
horizontal, `Ctrl-A -` para dividir na vertical e `Ctrl-A h/j/k/l` para navegar
entre painéis. O alias `tm` anexa à sessão `main` ou cria essa sessão.

`ai-tmux` cria uma sessão chamada `ai` com até quatro painéis, usando um único
painel lateral para o log do motor atualmente selecionado:

1. servidor do motor selecionado (TurboQuant por padrão);
2. log do motor selecionado (TurboQuant ou llama.cpp, ocupando toda a lateral);
3. monitor de CPU/RAM/swap/temperatura;
4. log do Laya, quando habilitado.

O quarto painel pode ficar sem texto enquanto o TurboQuant não escreve novas
linhas; ele é um `tail -F` aguardando eventos, não um shell travado.

## Acesso remoto por SSH e Tailscale

No celular, o instalador fornece:

```sh
ssh-start       # inicia sshd em 0.0.0.0:8022
ssh-status      # verifica se o sshd está ativo
```

No Arch Linux, conecte usando o IP Tailscale do celular:

```sh
ssh -t -p 8022 u0_a424@100.115.214.83 \
  'export TERM=xterm-256color; source ~/.zshrc; ai-tmux'
```

Para acompanhar um log sem abrir tmux:

```sh
ssh -p 8022 u0_a424@100.115.214.83 \
  'tail -f ~/ai/logs/server.log'
```

O usuário SSH é o usuário do Termux. Defina a senha no celular com `passwd`.
O acesso usa a porta 8022, não a porta 22 padrão de servidores Linux.

O instalador inclui `termux-services` e tenta habilitar o serviço `sshd`, para
que ele volte automaticamente após reiniciar o Termux. Depois da instalação,
abra uma nova sessão do Termux uma vez. Se necessário, inicie manualmente com
`ssh-start`.

### Acesso sem senha no padrão de VPS

#### Rodar no celular (Termux)

Depois de executar o instalador, abra uma nova sessão do Termux e rode:

```sh
ssh-status
ssh-start
mkdir -p ~/.ssh
chmod 700 ~/.ssh
touch ~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys
```

#### Rodar no PC (Arch Linux)

Gere uma chave do PC, caso ainda não exista, e copie a chave pública para o
host Termux. A senha é solicitada apenas nesta etapa inicial:

```sh
ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519
ssh-copy-id -p 8022 u0_a424@100.115.214.83
```

Depois, crie `~/.ssh/config` no Arch Linux:

```sshconfig
Host celular-ai
    HostName 100.115.214.83
    User u0_a424
    Port 8022
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
    RequestTTY force
    PreferredAuthentications publickey
    PasswordAuthentication no
```

A conexão passa a ser:

```sh
ssh celular-ai
ssh celular-ai 'tail -f ~/ai/logs/server.log'
ssh celular-ai 'export TERM=xterm-256color; source ~/.zshrc; ai-tmux'
```

`ssh-copy-id` pede a senha apenas durante a configuração inicial. Depois disso,
o acesso usa a chave e não solicita senha.

## Diagnóstico rápido

```sh
ai status
ai logs
curl http://127.0.0.1:8080/health
curl http://127.0.0.1:8080/v1/models
termux-ssh-status
```

Se o Vectora estiver no Arch Linux, teste o caminho completo pelo Tailscale:

```sh
ai_api_key="$(ssh celular-ai 'source ~/ai/config/server.conf; printf %s "$API_KEY"')"
model_id="$(curl -fsS -H "Authorization: Bearer $ai_api_key" \
  http://100.115.214.83:8080/v1/models | jq -r '.data[0].id')"
curl http://100.115.214.83:8080/v1/chat/completions \
  -H "Authorization: Bearer $ai_api_key" \
  -H 'Content-Type: application/json' \
  -d "$(jq -nc --arg model "$model_id" \
    '{model:$model,messages:[{role:"user",content:"Olá, celular"}]}')"
```

O build atual usa CPU ARM/NEON; a mensagem `no usable GPU found` é esperada.
Erros informando que o número de tokens excede o contexto indicam limite de
memória/contexto, não falha de rede. Nunca versionar ou publicar a chave real
da API; se ela for exposta, gere outra em `~/ai/config/server.conf`.
