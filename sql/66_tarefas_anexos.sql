-- ════════════════════════════════════════════════════════════════
-- 66. ANEXOS NAS TAREFAS (imagem e PDF)
-- Rodar uma vez no SQL Editor do Supabase. Pode rodar de novo sem medo.
--
-- O que cria:
--   1. Tabela task_anexos: a "ficha" de cada arquivo (de qual tarefa é,
--      nome, tipo, tamanho, quem enviou e quando).
--   2. Tabela task_anexos_lixo: fila dos arquivos que precisam ser
--      apagados do armazenamento.
--   3. Bucket privado 'tarefas-anexos', com limite de tipo e tamanho
--      garantido pelo servidor.
--
-- Por que existe a fila de lixo: quando uma tarefa é excluída, o banco
-- apaga as fichas dos anexos sozinho (on delete cascade), mas o SQL não
-- consegue apagar o arquivo em si do armazenamento. Então um gatilho
-- anota o caminho na fila, e a tela apaga o arquivo na sequência. Assim
-- não sobra print de cliente esquecido, venha a exclusão de onde vier.
-- ════════════════════════════════════════════════════════════════

-- ──────────── 1. FICHA DOS ANEXOS ────────────
create table if not exists public.task_anexos (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references public.tasks(id) on delete cascade,
  caminho text not null unique,          -- onde o arquivo está no bucket
  nome text not null check (char_length(nome) between 1 and 200),
  tipo text not null check (tipo in ('image/png','image/jpeg','image/webp','image/gif','application/pdf')),
  tamanho integer not null check (tamanho > 0 and tamanho <= 10485760),  -- até 10 MB
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now()
);
create index if not exists idx_task_anexos_task on public.task_anexos(task_id);

alter table public.task_anexos enable row level security;
drop policy if exists "task_anexos_admin" on public.task_anexos;
create policy "task_anexos_admin" on public.task_anexos
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- ──────────── 2. FILA DE ARQUIVOS A APAGAR ────────────
create table if not exists public.task_anexos_lixo (
  caminho text primary key,
  created_at timestamptz not null default now()
);

alter table public.task_anexos_lixo enable row level security;
drop policy if exists "task_anexos_lixo_admin" on public.task_anexos_lixo;
create policy "task_anexos_lixo_admin" on public.task_anexos_lixo
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- Toda ficha apagada (direto ou junto com a tarefa) deixa o caminho na fila.
-- security definer: a exclusão pode vir de outra função do banco, e a
-- anotação na fila precisa acontecer de qualquer jeito.
create or replace function public.task_anexos_para_lixo()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.task_anexos_lixo (caminho)
  values (old.caminho)
  on conflict (caminho) do nothing;
  return old;
end;
$$;

revoke all on function public.task_anexos_para_lixo() from public, anon, authenticated;

drop trigger if exists trg_task_anexos_para_lixo on public.task_anexos;
create trigger trg_task_anexos_para_lixo
  after delete on public.task_anexos
  for each row execute function public.task_anexos_para_lixo();

-- ──────────── 3. BUCKET PRIVADO ────────────
-- Bucket próprio (não o 'gestao-files' dos contratos) para o limite de
-- tipo e de tamanho valer no servidor, e não só na tela.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('tarefas-anexos', 'tarefas-anexos', false, 10485760,
        array['image/png','image/jpeg','image/webp','image/gif','application/pdf'])
on conflict (id) do update
  set public = false,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- Se der erro de permissão nas linhas abaixo, crie a policy pela
-- interface: Storage → tarefas-anexos → Policies → New policy.
drop policy if exists "tarefas_anexos_admin" on storage.objects;
create policy "tarefas_anexos_admin" on storage.objects
  for all to authenticated
  using      (bucket_id = 'tarefas-anexos' and public.is_admin())
  with check (bucket_id = 'tarefas-anexos' and public.is_admin());
