# Dotfiles

Arquivos de configuração do Linux, automação de inicialização e utilitários
independentes; este repositório não é um aplicativo nem um framework.
Preserve as preferências pessoais e mantenha as alterações focadas na tarefa.

## Forma de trabalhar

- Continue enquanto o próximo passo estiver claro e dentro do escopo. Pergunte
  quando faltar uma informação essencial ou quando uma ação puder causar danos
  ainda não autorizados. Não é obrigatório criar um plano nem delegar tarefas.
- Prefira código fácil de entender e manter. Adicione abstrações, dependências
  ou funções compartilhadas somente quando resolverem uma necessidade concreta.
- Não transforme este arquivo em histórico de tarefas, conselhos óbvios ou
  regras especulativas. Registre detalhes técnicos duradouros em `docs/`, de
  preferência junto da documentação relacionada.

## Limites reais de segurança

- Arquivos rastreados e commits são públicos. Não inclua no Git segredos,
  detalhes privados dos hosts, credenciais, sessões, logs ou estado local da
  máquina. A configuração pessoal dos Raspberry Pi fica fora deste repositório
  e é gerenciada por `synchosts`.
- Configurações implantadas costumam ser links simbólicos para este checkout;
  alterações podem afetar imediatamente o ambiente em uso. Confira quem usa os
  caminhos, argumentos, padrões ou contratos de variáveis de ambiente antes de
  alterá-los.
- Nunca execute `install.sh` como forma de verificação. Para validar código,
  não dispare sincronizações, uploads, SSH, filas, alterações remotas nem
  recargas em produção: essas ações precisam de autorização para a tarefa.
  Prefira verificações isoladas.
- Durante uma instalação ativa, `scripts/dotjob status` mostra o job atual e
  `scripts/dotjob skip` interrompe somente esse job. Se o usuário enviar
  “skip” no chat enquanto a instalação estiver rodando neste mesmo ambiente,
  acione o controlador em vez de encerrar o instalador inteiro.
- Preserve o trabalho que não pertence à tarefa. Remova somente artefatos,
  processos, branches e worktrees temporários criados para ela, preservando
  primeiro qualquer trabalho útil.

## Convenções do repositório

- `README.md` explica a instalação e os cuidados de segurança; `docs/` contém
  detalhes de manutenção. Atualize a documentação afetada junto das mudanças.
- `config/paths.sh` define os caminhos compartilhados dos hosts. Preserve as
  substituições aceitas por `OM_PATHS_FILE`, a compatibilidade entre plataformas,
  os contratos dos interpretadores, as permissões de execução e os requisitos
  de execução sem interação. Prefira `$HOME` e as variáveis de caminho existentes
  a caminhos absolutos específicos da máquina.
- Mantenha notas persistentes em `./.scratch/`, nunca em commits.
- Crie worktrees em `~/sannux-data/worktrees/<repo>/<worktree_name>`.

## Verificações e entrega

- Faça verificações pontuais de sintaxe e comportamento. Para mudanças
  complexas ou arriscadas, desenvolva os testes primeiro e confira resultados
  observáveis. Wrappers simples e configurações estáticas não precisam de testes
  apenas para aumentar cobertura.
- Formate os arquivos alterados com as configurações existentes: `pyproject.toml`
  para Python e `.prettierrc.json` para Prettier. Evite mudanças sem relação com
  a tarefa.
- Para Python, execute Ruff para lint e formatação e Pyright nos arquivos
  afetados com `uv run --locked`, usando o `pyproject.toml` do repositório.
  Relate diagnósticos preexistentes em vez de ocultá-los. `.venv` é apenas para
  desenvolvimento, nunca uma dependência de execução implantada. Registre novos
  comandos Python sem extensão nas duas listas de descoberta do `pyproject.toml`.
- Para mudanças em `scripts/bq`, execute `python3 -m unittest tests/test_bq.py`.
- Revise o diff quanto à correção e à segurança dos dados públicos. Faça commit e
  push das mudanças da tarefa para a branch prevista, salvo orientação contrária.
  Informe as verificações feitas, impedimentos e reinicializações ou migrações
  necessárias; não as aplique sem avisar.
