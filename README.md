# Sorteio Online

Página estática para amigo secreto, sorteio de nomes e divisão em times, hospedada no GitHub Pages.

O amigo secreto tem dois modos:

- **Um link para o grupo todo** (usa Supabase): o organizador manda um link só, cada pessoa escolhe o próprio nome, cria um PIN e vê quem tirou.
- **Um link para cada pessoa** (sem servidor): descrito mais abaixo.

## Modo "um link para o grupo" (Supabase)

1. O organizador cria o sorteio. A função `sorteio_create` faz o sorteio **dentro do banco**, então o resultado nunca passa pelo navegador do organizador.
2. O organizador recebe um painel (`#g=<grupo>&a=<token>`) com o link do grupo (`#g=<grupo>`) e o status de cada pessoa: aguardando, entrou ou já viu.
3. Cada pessoa abre o link, toca no próprio nome e cria um PIN de 4 a 8 números. Depois de 5 PINs errados, o nome fica bloqueado por 15 minutos.
4. Se alguém pegar o nome errado, o organizador usa **Liberar** nesse nome e **Refazer sorteio**.

As tabelas ficam no schema privado `sorteio`, fora da API pública. O site só acessa o banco pelas funções `public.sorteio_*` de [supabase.sql](supabase.sql), e cada uma confere o PIN ou o token do organizador. O dono do projeto no Supabase ainda consegue ver as tabelas pelo painel do Supabase.

Para configurar em outro projeto: rode `supabase.sql` no SQL Editor do Supabase e preencha `SUPABASE_URL` e `SUPABASE_KEY` (a publishable key) no começo do script em `index.html`. No plano grátis, o projeto pausa depois de 7 dias sem acesso.

## Modo "um link para cada pessoa"

1. O organizador digita os participantes (e, se quiser, quem não pode tirar quem, valor, data e mensagem).
2. O sorteio acontece no navegador dele, com `crypto.getRandomValues`, e o resultado **não aparece na tela**.
3. A página gera um link por pessoa. O resultado vai embaralhado depois do `#` no link, e essa parte nunca é enviada ao servidor.
4. O organizador manda cada link (botão de copiar ou WhatsApp) e a pessoa abre e clica em "Revelar".

Os links ficam salvos no `localStorage` do organizador para ele poder enviar depois.

**Limitação:** o organizador tem os links de todo mundo e, se abrir o de outra pessoa, vê quem ela tirou. O embaralhamento só impede que o nome seja lido olhando o link. Não é uma proteção contra quem abre o link de propósito.

## Publicar no GitHub Pages

1. Crie um repositório no GitHub (ex.: `sorteio`).
2. Envie os arquivos:
   ```
   git init
   git add .
   git commit -m "Sorteio online"
   git branch -M main
   git remote add origin https://github.com/SEU-USUARIO/sorteio.git
   git push -u origin main
   ```
3. No repositório, vá em **Settings → Pages**, em *Source* escolha **Deploy from a branch**, branch `main`, pasta `/ (root)`, e salve.
4. Em um ou dois minutos a página fica disponível em `https://SEU-USUARIO.github.io/sorteio/`.

## Testar localmente

```
python -m http.server 8000
```

Depois abra http://localhost:8000.
