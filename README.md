# Dental Flow — infra

Execute o sistema inteiro clonando somente este repositório. As aplicações são compiladas pelo GitHub Actions e publicadas no Docker Hub; a sua máquina baixa as imagens e inicia frontend, API e MySQL com os dados fictícios da apresentação.

## Executar

Clone este repositório e dê dois cliques no arquivo do seu sistema. Não precisa de Java, Node, Maven nem login no Docker Hub.

| Sistema | Subir | Parar |
| --- | --- | --- |
| Windows | `subir.cmd` | `parar.cmd` |
| Linux ou WSL | `./subir.sh` | `./parar.sh` |
| macOS | `subir.command` | `./parar.sh` |

O lançador aguarda o site e a documentação da API antes de abrir as duas páginas no navegador. O site abre em [localhost:5180](http://localhost:5180) e o Swagger em [127.0.0.1:8080/dentalflow-api/v1/swagger-ui.html](http://127.0.0.1:8080/dentalflow-api/v1/swagger-ui.html). Os dois usam a mesma API e o mesmo banco da apresentação. Entre no site com `ana` (dentista), `carla` ou `marina` (recepção), senha `senha123`.

O script resolve as diferenças entre as máquinas:

- **Sem Docker:** oferece a instalação (winget no Windows, instalador oficial no Linux, Homebrew no macOS) ou abre a página de download.
- **Docker fechado:** abre o Docker Desktop, ou inicia o serviço no Linux, e espera ele responder. No Windows, usa o Docker de dentro do WSL quando só ele responde. No Linux, usa `sudo` quando o usuário ainda não tem permissão no Docker.
- **Versão mais recente:** faz `git pull` nos repositórios sem alterações locais. Com `backend` e `frontend` clonados ao lado de `infra`, monta a API e o site a partir desse código. Sem eles, baixa as imagens publicadas no Docker Hub.
- **Porta 5180 ocupada:** se for outra cópia do Dental Flow, oferece pará-la, mantendo os dados dela. Se for outro programa, avisa e sugere `--porta`.
- **Porta 8080 ocupada:** o lançador indica `--porta-swagger` para escolher outra porta.
- **Sessões:** grava em `.env` uma chave JWT própria da máquina, então o login continua válido depois de reiniciar.

Opções (iguais nos três sistemas):

| Opção | Efeito |
| --- | --- |
| `--restaurar-apresentacao` | guarda o banco atual em `backups/` e volta aos dados da apresentação |
| `--publicado` | usa as imagens do Docker Hub mesmo com o código ao lado |
| `--sem-atualizar` | não roda `git pull` |
| `--porta 5190` | usa outra porta para o site |
| `--porta-swagger 8081` | usa outra porta para o Swagger |
| `--sem-navegador` | exibe os dois endereços no terminal |

Para subir uma segunda cópia isolada (por exemplo, para testes), defina `DENTALFLOW_PROJETO` com outro nome e use outras portas. Execute `DENTALFLOW_PROJETO=dentalflow-teste DB_PORT=3320 ./subir.sh --porta 5190 --porta-swagger 8081` e pare com `DENTALFLOW_PROJETO=dentalflow-teste ./parar.sh`.

### Dados da apresentação

`docker/db/apresentacao.sql` traz uma clínica pequena com 2 dentistas, 70 pacientes, histórico desde junho de 2026 e agenda futura. Os scripts carregam esse arquivo na primeira subida e em `--restaurar-apresentacao`. As datas avançam em semanas inteiras até a semana atual, para a agenda e o Painel mostrarem sempre o mesmo cenário em relação a hoje. Antes da apresentação, rode `subir.cmd --restaurar-apresentacao` (ou `./subir.sh --restaurar-apresentacao`).

Rodar só `docker compose up` continua funcionando e usa `docker/db/dentalflow.sql`, o mesmo banco do E2E no CI.

As imagens públicas `jorglcs/dentalflow-backend:latest` e `jorglcs/dentalflow-frontend:latest` precisam ter sido publicadas ao menos uma vez pelas pipelines antes da primeira execução. O Compose aguarda o MySQL saudável antes da API e a API saudável antes do frontend. As imagens das aplicações oferecem verificações de saúde próprias.

## Serviços e persistência

| Serviço | Imagem | Acesso |
| --- | --- | --- |
| `web` | `jorglcs/dentalflow-frontend:latest` (nginx) | `localhost:5180`; encaminha `/dentalflow-api/` para a API |
| `backend` | `jorglcs/dentalflow-backend:latest` (Java 21) | porta interna 8080. Os lançadores usam `docker-compose.swagger.yml` para habilitar o Swagger e publicar a API em `127.0.0.1:8080` |
| `db` | `mysql:8.4` | só `127.0.0.1:3308` (não fica exposto na rede), usuário `root`, senha padrão de demonstração `1234` |
| `db-init` | `mysql:8.4` | roda uma vez a cada subida e termina: cria ou atualiza o usuário `dentalflow_app`, que a API usa sem poderes de administrador |

O SQL `docker/db/dentalflow.sql` é montado somente para leitura em `/docker-entrypoint-initdb.d/01_dentalflow.sql`. Contém estrutura, view do painel e dados fictícios. O MySQL importa o arquivo **somente quando o volume está vazio**. Nenhuma imagem própria de banco é compilada ou publicada.

O projeto continua se chamando `dentalflow`, com volume `db_data` (normalmente `dentalflow_db_data`), preservando o banco existente. `docker compose down` remove os containers e mantém os dados. Mudar `DB_PASSWORD` não altera automaticamente a senha de um banco já inicializado. O esquema é versionado pelo Flyway: na primeira subida ele marca o banco da demo como versão 1 e aplica as seguintes (por exemplo, a tabela `refresh_token` das sessões JWT), sem apagar dados.

## Atualizar e escolher versões

`docker compose up` consulta o Docker Hub em cada execução para buscar as imagens das aplicações (`pull_policy: always`). Containers já em execução não se atualizam sozinhos. Cada publicação da `main` gera `latest` e `sha-<commit completo>`; frontend e backend são publicados independentemente e devem manter compatibilidade entre si.

Para personalizar, copie `versoes.env` para `.env` e ajuste `BACKEND_TAG`, `FRONTEND_TAG`, `WEB_PORT`, `DB_PORT`, `DB_PASSWORD`, `APP_DB_USER`, `APP_DB_PASSWORD` ou `JWT_SECRET` (32+ caracteres; vazio, a API gera uma chave aleatória e as sessões abertas caem quando ela reinicia). Esse passo é opcional; o Compose já possui valores padrão. `versoes.env` é apenas um exemplo e não é carregado automaticamente. Variáveis do ambiente têm precedência sobre `.env`.

Para voltar a versões anteriores, defina as duas tags desejadas em `.env` e execute `docker compose up -d --wait`. Isso troca as aplicações, **não reverte o banco**. Atualizar o SQL ou as imagens não altera o esquema de volumes existentes: mudanças futuras de esquema exigem migrações explícitas e compatíveis.

## Scripts opcionais e reset

`parar.cmd` ou `./parar.sh` encerram os containers preservando os dados. `--resetar` continua aceito como sinônimo de `--restaurar-apresentacao`.

**Restaurar apaga o banco do projeto `dentalflow`**, depois de guardar uma cópia em `backups/antes_de_restaurar_<data>.sql`. Para recarregar essa cópia, importe o arquivo no MySQL da porta 3308. Pelo Compose puro, o reset equivalente é `docker compose down -v` seguido de `docker compose up`, que usa `dentalflow.sql` (dados em torno de 29/10/2026).

## Diagnóstico e validação

```bash
docker compose config --quiet
docker compose ps
docker compose logs backend db web
```

Se uma imagem não existir ou retornar acesso negado, verifique a primeira publicação das pipelines e a visibilidade pública dos repositórios Docker Hub. Em conflito de portas, configure `.env`. Não exponha esta configuração de demonstração como ambiente de produção.

Para testar o código dos repositórios irmãos antes de publicar imagens (backend e frontend clonados ao lado de `infra`), some `docker-compose.build.yml`: `docker compose -p dentalflow-validacao -f docker-compose.yml -f docker-compose.build.yml up -d --build --wait`, com `WEB_PORT` e `DB_PORT` livres. É o mesmo caminho do E2E real no CI do frontend.

Para validar a entrega sem afetar o banco de trabalho, use uma cópia isolada da infra com outro nome de projeto e portas livres, por exemplo `docker compose -p dentalflow-validacao up -d --wait` com `WEB_PORT` e `DB_PORT` distintos. Confirme login, consultas pela interface e preservação de um registro após `down` e nova subida. Teste atualização e seleção de uma tag anterior com versões efetivamente publicadas. O projeto separado deve ser usado também na limpeza para não apagar o volume de trabalho.
# Cópias automáticas e administração

O serviço `backup` cria uma cópia às 03h no fuso de São Paulo. Se a stack subir depois desse horário com a cópia do dia pendente, o serviço tenta criá-la em seguida. Guarda até sete diárias, quatro semanais aos domingos e quatro cópias anteriores a restaurações. A equipe técnica muda o horário e as quantidades na aba **Cópias de segurança**; o serviço lê a agenda do arquivo `schedule` da pasta de controle a cada volta e usa os valores acima se o arquivo faltar ou estiver inválido. Os arquivos ficam nos volumes `backups` e `backup_control` do projeto Compose. `docker compose down` preserva os volumes. A restauração da apresentação com `--restaurar-apresentacao` recria os volumes do projeto após exportar o banco atual para `infra/backups/`.

Para provisionar a conta técnica inicial, informe `DENTALFLOW_ADMIN_LOGIN` e `DENTALFLOW_ADMIN_PASSWORD` no ambiente ou no `.env` local e suba a stack. Os valores da demonstração das clínicas continuam nos dados de teste. Configure `BACKUP_DB_PASSWORD` e as credenciais da aplicação antes de usar um ambiente compartilhado. Restrinja o acesso aos volumes e aos arquivos baixados porque a cópia contém dados da clínica e hashes das contas.

A equipe técnica lista, baixa e restaura cópias pelo menu **Administração do sistema**. A restauração pede `RESTAURAR`, verifica a integridade e a versão Flyway, guarda uma cópia de segurança e substitui os dados em transação. Durante a aplicação, as rotas da clínica ficam indisponíveis. Após a confirmação do banco, a equipe entra novamente e confere o resultado. O banco preserva a estrutura vigente e o histórico de migração. Cópias feitas em outra versão do esquema podem ser baixadas para análise.

`docker compose logs backup` informa tentativas de cópia e resultado de restauração. O serviço também registra cada cópia, ensaio e restauração em `events.log` na pasta de controle (data, tipo, resultado, arquivo, segundos e motivo), guardando os 200 mais recentes; a aba **Cópias de segurança** mostra esse histórico. A proprietária recebe no Painel o aviso se faltar a cópia do dia anterior após o serviço começar a rodar.

## Ensaio de restauração

Uma vez por semana (domingo às 04h por padrão, depois da cópia do dia) e quando a equipe pede **Ensaiar agora**, o serviço restaura a cópia mais nova num banco separado, `dentalFlowEnsaio`, e confere cada tabela: verifica a soma e o gzip, exige a mesma versão do esquema, carrega a estrutura atual e os dados da cópia e compara o número de registros de cada tabela com o do arquivo. Depois apaga o banco de ensaio. O banco da clínica não é tocado. As cópias usam um `INSERT` por registro (`--skip-extended-insert`) para a contagem; o arquivo `.meta` indica isso na terceira linha. O usuário `dentalflow_backup` recebe todos os privilégios só em `dentalFlowEnsaio`, concedidos pelo `db-init`; em um volume criado antes desta versão, suba a stack de novo para o `db-init` aplicar a concessão. Cópias feitas antes de uma migração falham no ensaio com o motivo "o esquema mudou depois da cópia".

As cópias ficam no mesmo servidor. Se o disco falhar, elas vão junto: baixe uma cópia de vez em quando e guarde em outro lugar. A aba avisa enquanto não houver cópia fora do servidor.
