# Sorteio Online

Página estática para amigo secreto, sorteio de nomes e divisão em times. Roda inteira no navegador, sem servidor e sem banco de dados.

## Como funciona o amigo secreto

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
