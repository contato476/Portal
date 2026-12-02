-- ════════════════════════════════════════════════════════════════════
-- 59_CENTRAL_PARA_SALVOS.SQL
-- Peças da Central de conteúdo entram no quadro Salvos, com data (02/12/2026).
-- Depende do sql/50, sql/52 e sql/54.
--
-- POR QUÊ ISTO EXISTE: a Central (calendário) tinha peças que o motor
-- consegue escrever sozinho, mas elas não estavam no quadro, então não
-- entravam na fila. E o quadro não sabia o dia de postar de nenhum cartão.
--
-- O QUE MUDA
--   1. Cartão ganha "post_date" (dia de postar) e "central_id" (qual item
--      da Central ele é). O mesmo item da Central não vira dois cartões.
--   2. Nova origem: "calendario". Novo destino: "calendario" (tem data).
--   3. A fila do motor passa a atender primeiro quem tem data, da mais
--      próxima para a mais distante. Depois, tudo como antes (Radar IA na
--      frente, o mais novo antes).
--   4. Três cartões que já existem ganham a data da Central.
--   5. Seis peças da Central entram em "Quero fazer". Se já existir um
--      cartão em "Novas ideias" com a mesma pauta (as dores do Radar),
--      ele é aproveitado em vez de criar outro.
--
-- COMO USAR: cole o arquivo inteiro no SQL Editor e clique em RUN.
-- Pode rodar de novo: não duplica cartão nem volta etapa de ninguém.
-- ════════════════════════════════════════════════════════════════════


-- ──────────── 1. COLUNAS, ORIGEM E DESTINO ────────────
alter table public.salvos_ideias
  add column if not exists post_date  date,   -- dia de postar (vem da Central)
  add column if not exists central_id text;   -- id do item na Central, ex.: 1127-lojista

create unique index if not exists uq_salvos_central on public.salvos_ideias(central_id) where central_id is not null;
create index        if not exists idx_salvos_post_date on public.salvos_ideias(post_date) where post_date is not null;

alter table public.salvos_ideias drop constraint if exists salvos_ideias_origin_check;
alter table public.salvos_ideias drop constraint if exists salvos_origin_chk;
alter table public.salvos_ideias add  constraint salvos_origin_chk
  check (origin in ('varredura','link','exportacao','radar','calendario'));

alter table public.salvos_ideias drop constraint if exists salvos_destino_chk;
alter table public.salvos_ideias add  constraint salvos_destino_chk
  check (destino is null or destino in ('extra','proximo_mes','calendario'));


-- ──────────── 2. A FILA DO MOTOR (quem tem data vem primeiro) ────────────
-- Igual à do sql/54, com uma linha nova na ordenação: s.post_date.
create or replace function public.salvos_queue(p_token text)
returns table(tarefa text, ficha jsonb)
language plpgsql security definer set search_path = public
as $$
begin
  perform public.salvos_check_token(p_token);
  return query
    select t.tarefa, to_jsonb(s) - 'log'
    from public.salvos_ideias s
    left join public.radar_items r on r.id = s.radar_id
    cross join lateral (select case
        when s.stage = 'quero_fazer'                                        then 'texto'
        when s.stage = 'texto_aprovar' and s.adjust_request is not null     then 'ajuste_texto'
        when s.stage = 'gravar' and s.pasta is null                         then 'pasta'
        when s.stage = 'arte_aprovar' and s.chosen_format = 'reels' and s.adjust_request is not null then 'ajuste_video'
        when s.stage = 'arte_aprovar' and s.chosen_format = 'reels' and s.art_path is null            then 'video'
        when s.stage = 'arte_aprovar'  and s.adjust_request is not null     then 'ajuste_arte'
        when s.stage = 'arte_aprovar'  and s.art_url is null and s.art_path is null then 'arte'
        when s.stage = 'ideia' and s.status = 'novo' and s.analyzed_at is not null
             and (s.sketch_reels is null or s.sketch_carrossel is null)     then 'esbocos'
      end as tarefa) t
    where t.tarefa is not null
    order by case t.tarefa
               when 'ajuste_texto' then 1 when 'ajuste_arte' then 2 when 'ajuste_video' then 2
               when 'pasta' then 3 when 'texto' then 3
               when 'arte' then 4 when 'video' then 4 else 5 end,
             s.post_date nulls last,          -- NOVO: data mais próxima primeiro
             (s.origin = 'radar') desc,
             r.radar_date desc nulls last,
             s.stage_changed_at;
end $$;

revoke all on function public.salvos_queue(text) from public;
grant execute on function public.salvos_queue(text) to anon, authenticated;


-- ──────────── 3. CARTÕES QUE JÁ EXISTEM GANHAM A DATA ────────────
-- Só a data e a ligação com a Central. A etapa de cada um não muda.
update public.salvos_ideias set central_id = '1125-caderno', post_date = '2026-12-03', destino = 'calendario'
 where id = '076aa36a-362f-4f51-adb0-eeaa7f33f3d4' and central_id is null;   -- Uso IA só para fazer post (caderno)
update public.salvos_ideias set central_id = '1202-reuniao', post_date = '2026-12-09', destino = 'calendario'
 where id = 'd7538f4f-d00b-4118-b6ba-337632c7e993' and central_id is null;   -- Anotações de reunião
update public.salvos_ideias set central_id = '1214-atendimento', post_date = '2027-01-05', destino = 'calendario'
 where id = '3d649877-6571-4897-a206-14451e6dce37' and central_id is null;   -- Enquanto você está em atendimento


-- ──────────── 4. AS SEIS PEÇAS DA CENTRAL ────────────
do $$
declare
  p    record;
  v_id uuid;
begin
  for p in
    select * from (values
      ('1127-lojista', date '2026-12-07', 'carrossel',
       'Se eu fosse mentora de IA de uma lojista',
       'O que o Claude faria primeiro nesse negócio. Primeira peça da série por profissão, sugerida pela mentora. Um problema por slide, palpável, com o pedido e o que sai pronto.',
       'Stories de contexto: enquete "qual negócio eu pego no próximo?" com 4 opções. A profissão mais votada vira a segunda peça da série, em 07/01.',
       null),
      ('1207-financeiro', date '2026-12-14', 'carrossel',
       'Não sei fórmula de planilha. Dá para organizar o meu financeiro com o Claude?',
       'Dor do Radar. Mostra o resultado na tela, com números de exemplo (nunca dado real). Palavra FINANCEIRO nos comentários. Sem detalhe de imposto: para isso, o contador.',
       'Stories de contexto: enquete "você sabe quanto sobrou no mês passado?".',
       '%fórmula de planilha%'),
      ('1203-sistema', date '2026-12-16', 'reels',
       'Os 10% de sistema: um sistema sendo feito, do começo ao fim',
       'O que tem dentro, como ela pensa e o tamanho da entrega. Portal fictício nas cores dela, sem dado nem nome de cliente. Nunca dizer com qual ferramenta o sistema é feito.',
       'Stories de contexto: "sou especialista em IA e também faço sistemas personalizados, clientes me contratam para isso". Conferir com ela se grava falando ou se é vídeo de tela do portal fictício.',
       null),
      ('1218-retro', date '2026-12-18', 'carrossel',
       'O que saiu das minhas mãos em 2026 com o Claude',
       'Retrospectiva do ano, na linha visual do carrossel de outubro (retrospectiva, colagem e prints). Só o que é dela e verdadeiro: o que ela não confirmou fica entre colchetes.',
       null,
       null),
      ('1222-assinatura', date '2026-12-22', 'carrossel',
       'Pago assinatura de IA todo mês e quase não uso',
       'Dor do Radar. Agendar antes do recesso. Sem venda: período de festas, alcance baixo.',
       null,
       '%assinatura%quase não uso%'),
      ('1216-pedir', date '2027-01-12', 'carrossel',
       'Tenho a ferramenta, mas não sei o que pedir para ela',
       'Dor do Radar. Uma tarefa de gestão por slide, com o pedido e o resultado. Faz parte do aquecimento da aula de 20/01: convidar para o grupo.',
       null,
       '%não sei o que pedir%')
    ) as v(central_id, post_date, formato, titulo, resumo, nota, padrao)
  loop
    -- Já entrou numa rodada anterior deste arquivo: só acerta a data.
    if exists (select 1 from public.salvos_ideias where central_id = p.central_id) then
      update public.salvos_ideias set post_date = p.post_date where central_id = p.central_id;
      continue;
    end if;

    -- Existe um cartão em "Novas ideias" com a mesma pauta? Aproveita.
    v_id := null;
    if p.padrao is not null then
      select id into v_id from public.salvos_ideias
       where central_id is null and stage = 'ideia' and idea_title ilike p.padrao
       order by created_at desc limit 1;
    end if;

    if v_id is not null then
      update public.salvos_ideias set
        central_id    = p.central_id,
        post_date     = p.post_date,
        chosen_format = p.formato,
        destino       = 'calendario',
        idea_outline  = coalesce(idea_outline, p.resumo),
        notes         = concat_ws(E'\n', notes, 'Da Central: ' || p.resumo, p.nota),
        stage         = 'quero_fazer'      -- o gatilho do sql/50 anota no histórico
      where id = v_id;
    else
      insert into public.salvos_ideias
        (origin, central_id, post_date, source_url, creator,
         idea_title, idea_outline, idea_format, notes, fit,
         chosen_format, destino, stage, status, analyzed_at)
      values
        ('calendario', p.central_id, p.post_date, 'central:' || p.central_id, 'Central de conteúdo',
         p.titulo, p.resumo, p.formato, p.nota, 5,
         p.formato, 'calendario', 'quero_fazer', 'vou_postar', now())
      on conflict do nothing;
    end if;
  end loop;
end $$;


-- Conferência: os cartões com data, na ordem em que o motor vai atender.
select to_char(post_date, 'DD/MM/YYYY') as postar_em, central_id, stage as etapa,
       chosen_format as formato, origin as origem, left(idea_title, 70) as titulo
  from public.salvos_ideias
 where post_date is not null
 order by post_date;
