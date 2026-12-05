# Dental Flow — infra

Execute o sistema inteiro clonando somente este repositório. As aplicações são compiladas pelo GitHub Actions e publicadas no Docker Hub; a sua máquina baixa as imagens e inicia frontend, API e MySQL com os dados fictícios da apresentação.

## Executar

Requer Docker Engine com Compose v2 atualizado, ou Docker Desktop aberto, e acesso à internet. Não precisa de Java, Node, Maven, login no Docker Hub ou arquivo `.env`.

```bash
git clone https://github.com/DentalFlow-SPTECH/infra.git
cd infra
docker compose up
```

Abra **http://localhost:5180** após a inicialização. Entre com `ana` (dentista) ou `carla` (recepção), senha `senha123`. O comando acompanha os logs; para executar em segundo plano, use `docker compose up -d --wait`.

As imagens públicas `jorglcs/dentalflow-backend:latest` e `jorglcs/dentalflow-frontend:latest` precisam ter sido publicadas ao menos uma vez pelas pipelines antes da primeira execução. O Compose aguarda o MySQL saudável antes da API e a API saudável antes do frontend. As imagens das aplicações oferecem verificações de saúde próprias.

## Serviços e persistência

| Serviço | Imagem | Acesso |
| --- | --- | --- |
| `web` | `jorglcs/dentalflow-frontend:latest` (nginx) | `localhost:5180`; encaminha `/dentalflow-api/` para a API |
| `backend` | `jorglcs/dentalflow-backend:latest` (Java 21) | porta 8080 somente na rede interna |
| `db` | `mysql:8.4` | só `127.0.0.1:3308` (não fica exposto na rede), usuário `root`, senha padrão de demonstração `1234` |
| `db-init` | `mysql:8.4` | roda uma vez a cada subida e termina: cria ou atualiza o usuário `dentalflow_app`, que a API usa sem poderes de administrador |

O SQL `docker/db/dentalflow.sql` é montado somente para leitura em `/docker-entrypoint-initdb.d/01_dentalflow.sql`. Contém estrutura, view do painel e dados fictícios. O MySQL importa o arquivo **somente quando o volume está vazio**. Nenhuma imagem própria de banco é compilada ou publicada.

O projeto continua se chamando `dentalflow`, com volume `db_data` (normalmente `dentalflow_db_data`), preservando o banco existente. `docker compose down` remove os containers e mantém os dados. Mudar `DB_PASSWORD` não altera automaticamente a senha de um banco já inicializado. O esquema é versionado pelo Flyway: na primeira subida ele marca o banco da demo como versão 1 e aplica as seguintes (por exemplo, a tabela `refresh_token` das sessões JWT), sem apagar dados.

## Atualizar e escolher versões

`docker compose up` consulta o Docker Hub em cada execução para buscar as imagens das aplicações (`pull_policy: always`). Containers já em execução não se atualizam sozinhos. Cada publicação da `main` gera `latest` e `sha-<commit completo>`; frontend e backend são publicados independentemente e devem manter compatibilidade entre si.

Para personalizar, copie `versoes.env` para `.env` e ajuste `BACKEND_TAG`, `FRONTEND_TAG`, `WEB_PORT`, `DB_PORT`, `DB_PASSWORD`, `APP_DB_USER`, `APP_DB_PASSWORD` ou `JWT_SECRET` (32+ caracteres; vazio, a API gera uma chave aleatória e as sessões abertas caem quando ela reinicia). Esse passo é opcional; o Compose já possui valores padrão. `versoes.env` é apenas um exemplo e não é carregado automaticamente. Variáveis do ambiente têm precedência sobre `.env`.

Para voltar a versões anteriores, defina as duas tags desejadas em `.env` e execute `docker compose up -d --wait`. Isso troca as aplicações, **não reverte o banco**. Atualizar o SQL ou as imagens não altera o esquema de volumes existentes: mudanças futuras de esquema exigem migrações explícitas e compatíveis.

## Scripts opcionais e reset

`./subir.sh` (Linux/macOS) ou `subir.cmd` (Windows) iniciam o mesmo Compose em segundo plano, aguardam a saúde dos serviços e abrem o navegador. Aceitam `--sem-navegador` e `--resetar`. `./parar.sh` ou `parar.cmd` encerram os containers preservando os dados.

**Reset apaga todos os dados do volume do projeto.** Para voltar à demonstração, use `./subir.sh --resetar` ou, explicitamente:

```bash
docker compose down -v
docker compose up
```

Use somente com dados descartáveis ou após backup. Os dados da demonstração giram em torno de 29/10/2026; use a Agenda para navegar até essa semana.

## Diagnóstico e validação

```bash
docker compose config --quiet
docker compose ps
docker compose logs backend db web
```

Se uma imagem não existir ou retornar acesso negado, verifique a primeira publicação das pipelines e a visibilidade pública dos repositórios Docker Hub. Em conflito de portas, configure `.env`. Não exponha esta configuração de demonstração como ambiente de produção.

Para testar o código dos repositórios irmãos antes de publicar imagens (backend e frontend clonados ao lado de `infra`), some `docker-compose.build.yml`: `docker compose -p dentalflow-validacao -f docker-compose.yml -f docker-compose.build.yml up -d --build --wait`, com `WEB_PORT` e `DB_PORT` livres. É o mesmo caminho do E2E real no CI do frontend.

Para validar a entrega sem afetar o banco de trabalho, use uma cópia isolada da infra com outro nome de projeto e portas livres, por exemplo `docker compose -p dentalflow-validacao up -d --wait` com `WEB_PORT` e `DB_PORT` distintos. Confirme login, consultas pela interface e preservação de um registro após `down` e nova subida. Teste atualização e seleção de uma tag anterior com versões efetivamente publicadas. O projeto separado deve ser usado também na limpeza para não apagar o volume de trabalho.
