-- ════════════════════════════════════════════════════════════════════
-- 73 · JORNADA AUTOMÁTICA (etapa 5): ROTINA DIÁRIA, AVISOS E MENSAGENS · 08/12/2026
-- Rode este arquivo INTEIRO no SQL Editor do Supabase DO SISTEMA
-- (jvtjhfganuuefswbnbrk), depois do 71 e do 72. Pode rodar mais de uma vez.
--
-- O que entra:
--   1. Mensagem pronta em cada passo (vira botão do WhatsApp no CRM).
--      {nome} = primeiro nome da cliente · {portal} = endereço do portal.
--   2. Três avisos automáticos, com regras que você ajusta em
--      Configurações > Jornada:
--        · atraso          passo vencido há X dias
--        · sem_acesso      recebeu o link e não entrou no portal em X dias
--        · clube_vencendo  acesso ao Clube termina em X dias
--      Cada aviso vira: linha do tempo da cliente + Novidades + tarefa.
--      Nada é enviado sozinho: a mensagem fica pronta e você clica.
--   3. A rotina roda todo dia às 7h (agendamento do banco). Se o
--      agendamento não estiver disponível, ela roda quando você abre o CRM.
-- ════════════════════════════════════════════════════════════════════


-- ──────────── 1. COLUNAS NOVAS ────────────
alter table public.crm_jornada_passos add column if not exists mensagem text;
alter table public.crm_jornada_itens
  add column if not exists mensagem        text,
  add column if not exists aviso_atraso_em timestamptz;   -- quando o atraso deste passo já foi avisado

-- Aviso com mensagem pronta, e uma "chave" que impede o mesmo aviso duas vezes.
alter table public.crm_jornada_eventos
  add column if not exists mensagem text,
  add column if not exists chave    text;
create unique index if not exists crm_jornada_eventos_chave_idx
  on public.crm_jornada_eventos (chave) where chave is not null;

-- Novidades aceita a origem "jornada".
alter table public.novidades drop constraint if exists novidades_origem_check;
alter table public.novidades add constraint novidades_origem_check
  check (origem in ('aplicacao','masterclass','teste','desafio','clube','jornada'));

-- Mudou o prazo de um passo: o aviso de atraso volta a valer para ele.
create or replace function public.jornada__ao_mudar_prazo()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if new.prazo is distinct from old.prazo then new.aviso_atraso_em := null; end if;
  return new;
end $$;

drop trigger if exists crm_jornada_itens_prazo on public.crm_jornada_itens;
create trigger crm_jornada_itens_prazo
  before update of prazo on public.crm_jornada_itens
  for each row execute function public.jornada__ao_mudar_prazo();


-- ──────────── 2. REGRAS DOS AVISOS (editáveis em Configurações) ────────────
create table if not exists public.crm_jornada_regras (
  codigo     text primary key check (codigo in ('atraso','sem_acesso','clube_vencendo')),
  ativo      boolean not null default true,
  dias       int not null check (dias between 0 and 365),
  mensagem   text check (mensagem is null or length(mensagem) <= 1000),
  updated_at timestamptz not null default now()
);

alter table public.crm_jornada_regras enable row level security;
drop policy if exists admin_all on public.crm_jornada_regras;
create policy admin_all on public.crm_jornada_regras for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
revoke all on public.crm_jornada_regras from anon;

insert into public.crm_jornada_regras (codigo, dias, mensagem) values
  ('atraso', 2, null),
  ('sem_acesso', 3, 'Oi, {nome}! Seu acesso ao portal Mãos na IA já está liberado. Conseguiu entrar? Se precisar, eu te mando o link de novo: {portal}'),
  ('clube_vencendo', 30, 'Oi, {nome}! Seu acesso ao Clube Mãos na IA vai até {data}. Quer que eu te mande as opções para continuar?')
on conflict (codigo) do nothing;


-- ──────────── 3. REGISTRAR UM AVISO ────────────
-- Linha do tempo + Novidades + tarefa. Com chave, o mesmo aviso nunca
-- entra duas vezes. Devolve true quando o aviso é novo.
create or replace function public.jornada__avisar(
  p_deal uuid, p_membro uuid, p_titulo text, p_texto text,
  p_mensagem text default null, p_chave text default null
)
returns boolean
language plpgsql security definer set search_path = public
as $$
declare
  v_hoje    date := (now() at time zone 'America/Sao_Paulo')::date;
  v_ev      uuid;
  v_contato uuid;
  v_tarefa  uuid;
begin
  insert into public.crm_jornada_eventos (deal_id, membro_id, tipo, texto, mensagem, chave)
  values (p_deal, p_membro, 'aviso', left(p_titulo || E'\n' || p_texto, 2000), p_mensagem, p_chave)
  on conflict (chave) where chave is not null do nothing
  returning id into v_ev;
  if v_ev is null then return false; end if;

  select contact_id into v_contato from public.crm_deals where id = p_deal;

  insert into public.novidades (origem, source_id, titulo, resumo, dados, contact_id, deal_id)
  values ('jornada', v_ev, left(p_titulo, 200), left(p_texto, 1000), '{}'::jsonb, v_contato, p_deal)
  on conflict (origem, source_id) do nothing;

  -- Tarefa: se já existe uma aberta com o mesmo título para o negócio, só atualiza.
  select id into v_tarefa from public.tasks
   where deal_id = p_deal and title = left(p_titulo, 200) and status in ('pendente','em_andamento')
   limit 1;
  if v_tarefa is null then
    insert into public.tasks (title, description, priority, status, start_date, due_date, deal_id)
    values (left(p_titulo, 200),
            left(p_texto || coalesce(E'\n\nMensagem pronta (botão do WhatsApp na jornada da cliente, no CRM):\n' || p_mensagem, ''), 4000),
            'alta', 'pendente', v_hoje, v_hoje, p_deal);
  else
    update public.tasks set description = left(p_texto, 4000), due_date = v_hoje where id = v_tarefa;
  end if;
  return true;
end $$;

revoke all on function public.jornada__avisar(uuid, uuid, text, text, text, text) from public, anon, authenticated;


-- ──────────── 4. A ROTINA DIÁRIA ────────────
-- Olha o estado de hoje e avisa só o que ainda não foi avisado.
-- Pode rodar várias vezes no mesmo dia sem repetir nada.
create or replace function public.jornada__rotina()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_hoje   date := (now() at time zone 'America/Sao_Paulo')::date;
  v_portal constant text := 'https://mentoria.jpgestaodescomplicada.com';
  r_atr    public.crm_jornada_regras%rowtype;
  r_acc    public.crm_jornada_regras%rowtype;
  r_ven    public.crm_jornada_regras%rowtype;
  x        record;
  v_msg    text;
  n_marc   int := 0;
  n_atr    int := 0;
  n_acc    int := 0;
  n_ven    int := 0;
begin
  select * into r_atr from public.crm_jornada_regras where codigo = 'atraso';
  select * into r_acc from public.crm_jornada_regras where codigo = 'sem_acesso';
  select * into r_ven from public.crm_jornada_regras where codigo = 'clube_vencendo';

  -- 0) Rede de segurança: confere de novo os passos que se marcam sozinhos.
  begin
    select coalesce(sum(public.jornada__reavaliar(m.id)), 0) into n_marc
      from (select distinct membro_id as id from public.crm_deals
             where membro_id is not null and pipeline = 'ia' and stage = 'fechado') m;
  exception when others then
    insert into public.crm_jornada_eventos (tipo, texto) values ('erro', 'Rotina diária (conferir passos): ' || left(sqlerrm, 300));
  end;

  -- 1) Passos atrasados: um aviso por cliente, com a lista dos passos.
  if r_atr.ativo then
    begin
      for x in
        select d.id as deal_id, d.membro_id,
               coalesce(nullif(btrim(c.name), ''), d.title) as nome,
               array_agg(it.id) as ids, count(*)::int as n,
               string_agg('· ' || it.titulo || ' (até ' || to_char(it.prazo, 'DD/MM') || ')', E'\n' order by it.ordem) as lista
          from public.crm_jornada_itens it
          join public.crm_deals d on d.id = it.deal_id and d.pipeline = 'ia' and d.stage = 'fechado'
          left join public.crm_contacts c on c.id = d.contact_id
         where it.feito_em is null and it.aviso_atraso_em is null
           and it.prazo is not null and it.prazo <= v_hoje - r_atr.dias
         group by d.id, d.membro_id, c.name, d.title
      loop
        perform public.jornada__avisar(x.deal_id, x.membro_id,
          'Jornada atrasada · ' || x.nome,
          case when x.n = 1 then '1 passo atrasado:' else x.n || ' passos atrasados:' end || E'\n' || x.lista);
        update public.crm_jornada_itens set aviso_atraso_em = now() where id = any(x.ids);
        n_atr := n_atr + 1;
      end loop;
    exception when others then
      insert into public.crm_jornada_eventos (tipo, texto) values ('erro', 'Rotina diária (atrasos): ' || left(sqlerrm, 300));
    end;
  end if;

  -- 2) Recebeu o link e ainda não entrou no portal.
  if r_acc.ativo then
    begin
      for x in
        select m.id as membro_id, m.nome, d.id as deal_id
          from public.mn_membros m
          join lateral (select d.id from public.crm_deals d
                         where d.membro_id = m.id and d.pipeline = 'ia' and d.stage = 'fechado'
                         order by d.closed_at desc nulls last limit 1) d on true
         where m.user_id is not null and m.primeiro_acesso_em is null
           and m.arquivado_em is null and m.status = 'ativa'
           and greatest(m.inicio,
                 coalesce((select min(e.created_at at time zone 'America/Sao_Paulo')::date
                             from public.crm_jornada_eventos e
                            where e.membro_id = m.id and e.tipo = 'acesso'), m.inicio)) <= v_hoje - r_acc.dias
      loop
        v_msg := replace(replace(r_acc.mensagem, '{nome}', split_part(btrim(x.nome), ' ', 1)), '{portal}', v_portal);
        if public.jornada__avisar(x.deal_id, x.membro_id,
             'Ainda não entrou no portal · ' || x.nome,
             'O link de acesso foi gerado há ' || r_acc.dias || ' dias ou mais e ela ainda não entrou.',
             v_msg, 'sem_acesso:' || x.membro_id) then
          n_acc := n_acc + 1;
        end if;
      end loop;
    exception when others then
      insert into public.crm_jornada_eventos (tipo, texto) values ('erro', 'Rotina diária (sem acesso): ' || left(sqlerrm, 300));
    end;
  end if;

  -- 3) Acesso ao Clube perto do fim (só de quem comprou; cortesia não tem jornada).
  if r_ven.ativo then
    begin
      for x in
        select m.id as membro_id, m.nome, m.clube_ate, d.id as deal_id
          from public.mn_membros m
          join lateral (select d.id from public.crm_deals d
                         where d.membro_id = m.id and d.pipeline = 'ia' and d.stage = 'fechado'
                         order by d.closed_at desc nulls last limit 1) d on true
         where m.arquivado_em is null and m.status = 'ativa'
           and m.clube_ate is not null and m.clube_ate between v_hoje and v_hoje + r_ven.dias
      loop
        v_msg := replace(replace(replace(r_ven.mensagem, '{nome}', split_part(btrim(x.nome), ' ', 1)),
                         '{portal}', v_portal), '{data}', to_char(x.clube_ate, 'DD/MM/YYYY'));
        if public.jornada__avisar(x.deal_id, x.membro_id,
             'Clube perto do fim · ' || x.nome,
             'O acesso ao Clube termina em ' || to_char(x.clube_ate, 'DD/MM/YYYY') || '. Hora de falar da renovação.',
             v_msg, 'vence:' || x.membro_id || ':' || x.clube_ate) then
          n_ven := n_ven + 1;
        end if;
      end loop;
    exception when others then
      insert into public.crm_jornada_eventos (tipo, texto) values ('erro', 'Rotina diária (Clube vencendo): ' || left(sqlerrm, 300));
    end;
  end if;

  return jsonb_build_object('passos_marcados', n_marc, 'atrasos', n_atr, 'sem_acesso', n_acc, 'clube_vencendo', n_ven);
end $$;

revoke all on function public.jornada__rotina() from public, anon, authenticated;

-- A versão que o CRM chama ao abrir: só a admin.
create or replace function public.jornada_rotina()
returns jsonb
language plpgsql security definer set search_path = public
as $$
begin
  if not public.is_admin() then raise exception 'Sem permissão'; end if;
  return public.jornada__rotina();
end $$;

revoke all on function public.jornada_rotina() from public, anon;
grant execute on function public.jornada_rotina() to authenticated;
revoke all on function public.jornada__ao_mudar_prazo() from public, anon, authenticated;


-- ──────────── 5. A CÓPIA DOS PASSOS LEVA A MENSAGEM ────────────
-- Igual à do sql/72, com a coluna "mensagem" na cópia.
create or replace function public.jornada__iniciar(p_deal uuid, p_inicio date default null, p_com_jornada boolean default true)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  d   public.crm_deals%rowtype;
  pr  public.crm_produtos%rowtype;
  ct  public.crm_contacts%rowtype;
  ex  public.mn_membros%rowtype;
  v_hoje    date := (now() at time zone 'America/Sao_Paulo')::date;
  v_inicio  date;
  v_email   text;
  v_nome    text;
  v_membro  uuid;
  v_portal  text := 'nao_se_aplica';
  v_passos  int := 0;
  v_base    date;
  v_ate     date;
  v_mentoria_ativa boolean;
begin
  select * into d from public.crm_deals where id = p_deal for update;
  if d.id is null then return jsonb_build_object('ok', false, 'motivo', 'negocio_nao_encontrado'); end if;
  if d.pipeline <> 'ia' or d.stage <> 'fechado' or d.produto_id is null then
    return jsonb_build_object('ok', false, 'motivo', 'nao_esta_em_ganho');
  end if;

  select * into pr from public.crm_produtos where id = d.produto_id;
  if d.contact_id is not null then
    select * into ct from public.crm_contacts where id = d.contact_id;
  end if;
  v_inicio := coalesce(p_inicio, (d.closed_at at time zone 'America/Sao_Paulo')::date, v_hoje);
  v_membro := d.membro_id;

  -- a) Portal ----------------------------------------------------------
  if v_membro is not null then
    v_portal := 'ja_ligado';
  elsif pr.portal_tipo is not null then
    v_email := lower(btrim(coalesce(ct.email, '')));
    if v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then
      v_portal := 'sem_email';
      insert into public.crm_jornada_eventos (deal_id, tipo, texto)
      values (d.id, 'pendencia', 'Cadastro no portal pendente: o contato está sem e-mail. Complete pelo botão "Ações do ganho".');
    else
      v_nome := coalesce(nullif(btrim(ct.name), ''), d.title);
      select * into ex from public.mn_membros where lower(email) = v_email;

      if ex.id is null then
        v_ate := case when pr.meses_clube > 0
                      then (v_inicio + make_interval(months => pr.meses_clube))::date - 1
                      else v_inicio - 1 end;
        insert into public.mn_membros (nome, email, whatsapp, negocio, tipo, plano, status, inicio, clube_ate, total_encontros)
        values (v_nome, v_email, nullif(btrim(ct.phone), ''), nullif(btrim(ct.company), ''),
                pr.portal_tipo, coalesce(pr.portal_plano, case pr.portal_tipo when 'clube' then 'clube_anual' else 'mentoria' end),
                'ativa', v_inicio, v_ate,
                case when pr.portal_tipo = 'mentorada' then pr.total_encontros else 0 end)
        returning id into v_membro;
        v_portal := 'criado';
      else
        v_mentoria_ativa := ex.tipo = 'mentorada' and ex.status = 'ativa' and ex.arquivado_em is null;
        v_base := case when ex.arquivado_em is null and ex.clube_ate is not null and ex.clube_ate >= v_inicio
                       then ex.clube_ate + 1 else v_inicio end;
        v_ate := case when ex.clube_ate is null and ex.arquivado_em is null then null
                      when pr.meses_clube > 0 then (v_base + make_interval(months => pr.meses_clube))::date - 1
                      else ex.clube_ate end;
        if pr.portal_tipo = 'mentorada' then
          update public.mn_membros
             set tipo = 'mentorada', plano = coalesce(pr.portal_plano, 'mentoria'), status = 'ativa',
                 inicio = v_inicio, total_encontros = pr.total_encontros, clube_ate = v_ate, arquivado_em = null
           where id = ex.id;
        elsif v_mentoria_ativa then
          update public.mn_membros set clube_ate = v_ate where id = ex.id;
        else
          update public.mn_membros
             set tipo = 'clube', plano = coalesce(pr.portal_plano, 'clube_anual'), status = 'ativa',
                 inicio = v_inicio, total_encontros = 0, clube_ate = v_ate, arquivado_em = null
           where id = ex.id;
        end if;
        v_membro := ex.id;
        v_portal := 'atualizado';
      end if;

      update public.crm_deals set membro_id = v_membro where id = d.id;
      insert into public.crm_jornada_eventos (deal_id, membro_id, tipo, texto)
      values (d.id, v_membro, 'portal',
              case v_portal when 'criado' then 'Cadastro criado no portal.' else 'Cadastro do portal atualizado.' end);
    end if;
  end if;

  -- b) Jornada: cópia dos passos ativos do produto (só se ainda não tem) --
  if p_com_jornada and not exists (select 1 from public.crm_jornada_itens where deal_id = d.id) then
    insert into public.crm_jornada_itens (deal_id, passo_id, titulo, descricao, ordem, prazo, conclui, conclui_num,
                                          visivel_cliente, titulo_cliente, mensagem)             -- NOVO: mensagem
    select d.id, p.id, p.titulo, p.descricao,
           (row_number() over (order by p.ordem, p.created_at))::int - 1,
           v_inicio + coalesce(p.dias, 0), p.conclui, p.conclui_num,
           p.visivel_cliente, p.titulo_cliente, p.mensagem                                       -- NOVO: mensagem
      from public.crm_jornada_passos p
     where p.produto_id = d.produto_id and p.arquivado_em is null;
    get diagnostics v_passos = row_count;
    if v_passos > 0 then
      insert into public.crm_jornada_eventos (deal_id, membro_id, tipo, texto)
      values (d.id, v_membro, 'ganho', 'Jornada iniciada: ' || v_passos || ' passos de ' || pr.nome || '.');
    end if;
  end if;

  -- c) Contato vira cliente ativa
  if ct.id is not null and ct.status <> 'ativo' then
    update public.crm_contacts set status = 'ativo' where id = ct.id;
  end if;

  -- d) O que já aconteceu no portal marca os passos na hora
  if v_membro is not null then
    perform public.jornada__reavaliar(v_membro);
  end if;

  return jsonb_build_object('ok', true, 'portal', v_portal, 'membro_id', v_membro, 'passos', v_passos);
end $$;

revoke all on function public.jornada__iniciar(uuid, date, boolean) from public, anon, authenticated;


-- ──────────── 6. MENSAGENS QUE JÁ ESTAVAM NO TÍTULO DOS PASSOS ────────────
update public.crm_jornada_passos set mensagem = 'Oi, {nome}! Conseguiu configurar? Me mostra!'
 where mensagem is null and titulo like 'Mensagem do dia 7:%';
update public.crm_jornada_passos set mensagem = 'Oi, {nome}! Como está até aqui?'
 where mensagem is null and titulo like 'Mensagem do meio:%';

-- Quem já está na jornada recebe a mensagem do passo de origem.
update public.crm_jornada_itens it
   set mensagem = p.mensagem
  from public.crm_jornada_passos p
 where p.id = it.passo_id and it.mensagem is null and p.mensagem is not null;


-- ──────────── 7. TODO DIA ÀS 7H ────────────
-- 10h no horário do banco (UTC) = 7h em São Paulo. Se o agendamento não
-- estiver disponível, nada quebra: a rotina roda quando você abre o CRM.
do $$
begin
  create extension if not exists pg_cron;
  perform cron.schedule('jornada-rotina-diaria', '0 10 * * *', 'select public.jornada__rotina()');
exception when others then
  raise notice 'Agendamento indisponível: %', sqlerrm;
end $$;

-- Roda uma vez agora e mostra o resultado.
select case when to_regclass('cron.job') is null
            then 'Sem agendamento no banco: a rotina roda quando você abre o CRM.'
            else 'Rotina agendada para todo dia às 7h.' end as agendamento,
       public.jornada__rotina() as resultado_de_agora;
