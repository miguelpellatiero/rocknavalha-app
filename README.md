# Barbearia Rock & Navalha

Site + app instalável (PWA) com agenda no Supabase e painel do barbeiro.

## Colocar no ar (GitHub Pages)
1. Crie o repositório e envie esta pasta (veja os comandos abaixo).
2. Settings > Pages > Source: `main` / `(root)`.
3. Site: https://miguelpellatiero.github.io/rocknavalha-app/

```
git init && git add . && git commit -m "Site Rock & Navalha"
git branch -M main
git remote add origin https://github.com/miguelpellatiero/rocknavalha-app.git
git push -u origin main
```

## Supabase (agenda, precos e painel)

1. Crie o projeto e execute no SQL Editor: `supabase/schema.sql`, depois `20261130_customer_booking.sql`, `20261130_one_active_booking_per_customer.sql`, `20261130_booking_for_another_customer.sql`, `20261130_admin_retention_limits.sql`, `20261130_barber_portal.sql`, `20261201_customer_profile_retention.sql`, `20261202_profile_privacy_acknowledgement.sql` e, por último, `20261203_monthly_finance_and_33_day_retention.sql`.
2. Em Authentication > URL Configuration, use `https://miguelpellatiero.github.io/rocknavalha-app/` como Site URL e adicione aos Redirect URLs `https://miguelpellatiero.github.io/rocknavalha-app/`, `https://miguelpellatiero.github.io/rocknavalha-app/admin.html` e `https://miguelpellatiero.github.io/rocknavalha-app/barbeiro.html`. Para desenvolvimento local, inclua tambem a URL e porta que seu servidor local usa.
3. Em Authentication > Sign In / Providers > Google, habilite Google e configure o OAuth Client ID e Client Secret do Google Cloud. No Google Cloud, use `https://miguelpellatiero.github.io` em Authorized JavaScript origins e a URL de callback exibida pelo Supabase (formato `https://SEU-PROJETO.supabase.co/auth/v1/callback`) em Authorized redirect URIs. A URL de callback do Google e a URL final do site sao diferentes.
4. Configure a Project URL e a chave publica (Publishable/anon) em assets/js/config.js. Nunca coloque service_role ou uma chave secret no frontend.
5. O barbeiro entra uma vez com sua conta Google ou e-mail/senha; depois associe essa conta a public.admins usando o SQL da secao Acesso do barbeiro.
6. Publique o site. Clientes agendam na pagina inicial; administradores gerenciam o sistema em `/admin.html` e barbeiros usam `/barbeiro.html`.

## Música
Coloque 4 arquivos em `assets/audio/` (`musica-1.mp3` ... `musica-4.mp3`), livres de direitos autorais. A cada visita toca a próxima faixa. Sem os arquivos, o botão ♫ some.

## Antes de divulgar
- Preencha o nome do responsável em `privacidade.html`.
- Confira horários e pacote no painel.
- Cadastre o site no Google Search Console e envie `sitemap.xml`.
- Sem domínio próprio, `robots.txt` e `sitemap.xml` na pasta do projeto não são lidos pelo Google; com domínio próprio (ou repositório `usuario.github.io`) passam a valer.

## Como funciona a agenda

A agenda usa o fuso America/Sao_Paulo. O cliente reserva com os dados do perfil ou escolhe agendar para outra pessoa, informando nome e telefone/WhatsApp. Cada conta pode manter apenas um agendamento ativo; concluido e cancelado nao contam como ativos.

No painel, o barbeiro atualiza servicos, precos, horarios e profissionais diretamente no Supabase. A agenda usa essas alterações; outras abas do site precisam ser atualizadas para buscar os novos dados. Em Bloqueios da agenda, pode fechar um periodo para feriados, Natal ou ferias, ou pausar todas as novas reservas. Esses bloqueios sao aplicados no banco. No celular, abra `/admin.html` e use **Instalar no celular**; se o navegador nao mostrar o botao, abra o menu e escolha **Instalar app** ou **Adicionar a tela inicial**. O painel instalado ainda precisa de internet para entrar e salvar no Supabase.

O painel limita as listas para nao baixar milhares de linhas em uma unica consulta. Ele mostra ate 100 itens de catalogo, bloqueios e proximos agendamentos (janela de 30 dias), e ate 50 cancelamentos recentes. O banco remove cancelamentos sete dias depois da data de cancelamento e apaga agendamentos que terminaram ha mais de 90 dias; os registros relacionados sao removidos em cascata. O limite de consulta e a limpeza reduzem crescimento e trafego, mas nao garantem que o projeto nunca atinja as cotas do plano: acompanhe o uso em **Supabase Dashboard > Usage**. No plano Free, a documentacao informa limite de 2 GB de disco por banco, com modo somente leitura a partir de 95%.

O cadastro do cliente requer confirmacao de e-mail. A sessao fica salva neste navegador ate a pessoa sair ou a sessao expirar; a senha nao e armazenada pelo site.
## Acesso do barbeiro ao painel

O painel separado fica em `/admin.html` e nao aparece na navegacao dos clientes. O endereco pode ser aberto, mas somente uma conta explicitamente incluida em `public.admins` e autenticada com MFA passa pela autorizacao do banco. Para autorizar o barbeiro, ele deve entrar uma vez com Google ou e-mail e senha, depois execute no SQL Editor:

```sql
insert into public.admins (user_id)
select id from auth.users where lower(email) = lower('EMAIL_DO_BARBEIRO')
on conflict (user_id) do nothing;
```

Depois, faca login em `/admin.html` com a mesma conta e configure o autenticador de dois fatores no primeiro acesso. Cadastro comum de cliente ou login Google nao concede papel de administrador. O painel permite editar servicos e precos, horarios, barbeiros e fechar periodos como feriados e ferias.

O login da agenda mantem a sessao autenticada neste navegador ate o cliente sair ou a sessao expirar. A senha nunca e gravada pelo site; o Supabase Auth gerencia a autenticacao.

## Portal individual do barbeiro

Execute `20261130_barber_portal.sql` por último no SQL Editor, depois das migrações da agenda e de retenção. O administrador cadastra ou ativa o profissional em `/admin.html` > **Barbeiros**. O barbeiro entra uma vez em `/barbeiro.html` com a conta Google ou e-mail que vai usar. Em seguida, o administrador volta a `/admin.html` > **Barbeiros**, escolhe o profissional, informa o mesmo e-mail da conta e toca em **Vincular conta**.

Depois do vínculo, o barbeiro entra em `/barbeiro.html` para consultar somente os próprios atendimentos, adicionar horários, atualizar status e fechar períodos da própria agenda. Serviços, preços, horários gerais, pacote, bloqueio global e outras configurações continuam disponíveis apenas em `/admin.html`. O banco aplica essa separação de acesso; esconder botões sozinho não seria uma proteção suficiente.

## Relatório mensal e retenção dos atendimentos

Depois da migração `20261203_monthly_finance_and_33_day_retention.sql`, o barbeiro abre o próprio atendimento e usa **Finalizar corte e registrar pagamento**. Ele informa valor recebido, forma de pagamento e observação; a conclusão e o registro financeiro são gravados juntos. O painel `/admin.html` > **Dashboard mensal** mostra cortes, faturamento recebido, cortes por barbeiro, serviços mais usados, pagamentos e atendimentos sem pagamento registrado. Antes de expirar, o painel avisa o administrador; use **Salvar relatório deste mês** para guardar o resumo agregado.

Os dados detalhados de atendimentos concluídos ficam por 33 dias a partir da conclusão e são apagados diariamente em lotes; cancelamentos continuam sendo removidos após 7 dias. As tabelas relacionadas também são excluídas. O relatório mensal salvo mantém apenas totais e agrupamentos, sem nome, telefone, observações ou dados individuais. A rotina roda às 03:20 no horário de Brasília e apaga até 250 registros por execução.

## Perfil e retenção das contas de clientes

No botão **Perfil**, o cliente vê nome, telefone e e-mail, pode sair para trocar de conta ou pedir a exclusão permanente. A exclusão cancela horários futuros, anonimiza o contato e as observações dos agendamentos, remove o perfil, a conta de autenticação e a inscrição promocional. A agenda mantém apenas registros anonimizados conforme os prazos operacionais. Administradores e barbeiros precisam ser desvinculados pelo responsável antes de excluir suas contas.

Uma rotina diária remove até 50 contas de clientes que passaram 30 dias sem um agendamento concluído; para quem nunca concluiu um, a contagem começa na data de cadastro. Contas com horário ativo e contas de funcionários são preservadas. Depois da remoção, a pessoa precisa criar uma conta novamente para agendar.

## Customer cancellation rules

After running the migrations above, also apply supabase/migrations/20261201_customer_cancellation_and_barber_status.sql in the SQL Editor. The customer who owns the appointment can cancel a pending or confirmed booking only at least three hours before it starts. Barbers and admins cannot cancel or reactivate a cancelled appointment. Recent cancellations remain visible to the barber as **Cancelled**, and the released time slot can be booked for another customer.

