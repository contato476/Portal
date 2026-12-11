-- ════════════════════════════════════════════════════════════════════
-- 83 · TAREFAS DIÁRIAS COM DATA, GRUPO E MENSAGEM PRONTA · 11/12/2026
-- Rode este arquivo no SQL Editor do Supabase DO SISTEMA (jvtjhfganuuefswbnbrk).
-- Pode rodar mais de uma vez: só cria o que ainda não existe.
--
-- Para que serve: os rituais do grupo do Clube (uma mensagem por dia útil).
-- A coluna "Tarefas diárias" do quadro passa a mostrar, além dos lembretes
-- fixos, o que tem data marcada para HOJE, com a mensagem pronta e o botão
-- de copiar.
--
-- O que muda na tabela tarefas_diarias (sql/33):
--   data        dia em que o lembrete aparece. Vazio = aparece todo dia,
--               como sempre foi. Nada do que já existe muda.
--   grupo       de onde é o lembrete (ex.: "Clube"). Vira uma etiqueta.
--   mensagem    texto pronto para copiar e colar no grupo.
--   imagem_url  endereço da imagem que acompanha a mensagem (opcional).
--   enviado_em  quando ela marcou "enviada". Vazio = ainda não enviou.
-- A RLS (só admin) do sql/33 continua valendo para as colunas novas.
-- ════════════════════════════════════════════════════════════════════

alter table public.tarefas_diarias
  add column if not exists data        date,
  add column if not exists grupo       text,
  add column if not exists mensagem    text,
  add column if not exists imagem_url  text,
  add column if not exists enviado_em  timestamptz;

-- Limites de tamanho, para o banco recusar texto exagerado mesmo que a
-- tela falhe na validação. (drop + add deixa o arquivo repetível.)
alter table public.tarefas_diarias drop constraint if exists tarefas_diarias_grupo_tam;
alter table public.tarefas_diarias add  constraint tarefas_diarias_grupo_tam
  check (grupo is null or char_length(grupo) between 1 and 40);

alter table public.tarefas_diarias drop constraint if exists tarefas_diarias_mensagem_tam;
alter table public.tarefas_diarias add  constraint tarefas_diarias_mensagem_tam
  check (mensagem is null or char_length(mensagem) <= 4000);

alter table public.tarefas_diarias drop constraint if exists tarefas_diarias_imagem_tam;
alter table public.tarefas_diarias add  constraint tarefas_diarias_imagem_tam
  check (imagem_url is null or char_length(imagem_url) <= 500);

-- A tela busca "sem data OU com data de hoje em diante": este índice
-- deixa essa busca rápida mesmo com um lembrete por dia até junho.
create index if not exists tarefas_diarias_data_idx
  on public.tarefas_diarias (data) where arquivado_em is null;

-- Conferência: deve listar as cinco colunas novas.
select column_name, data_type
  from information_schema.columns
 where table_schema = 'public' and table_name = 'tarefas_diarias'
   and column_name in ('data','grupo','mensagem','imagem_url','enviado_em')
 order by column_name;
