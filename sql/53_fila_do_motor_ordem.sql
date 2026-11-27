-- ════════════════════════════════════════════════════════════════════
-- 53_FILA_DO_MOTOR_ORDEM.SQL
-- Corrige a ordem da fila do motor dos salvos (27/11/2026).
-- Depende do sql/52_radar_para_salvos.sql.
--
-- POR QUÊ ISTO EXISTE: o sql/52 pôs os cartões do Radar IA na frente de
-- tudo. Com 96 cartões do Radar chegando de uma vez, o motor faria 96
-- esboços antes dos textos que você já tinha pedido em "Quero fazer".
--
-- A ORDEM AGORA
--   1. O que você já escolheu: ajuste de texto, ajuste de arte, texto, arte.
--   2. Depois, os esboços das ideias novas.
--   Dentro de cada um desses grupos, o Radar IA vem primeiro, e entre os
--   cartões do Radar, a novidade mais recente vem primeiro.
--
-- O limite de esboços por rodada (10) fica nas instruções do motor, não
-- aqui: a fila continua mostrando tudo o que falta.
--
-- COMO USAR: cole o arquivo inteiro no SQL Editor e clique em RUN.
-- Pode rodar de novo. Não mexe em nenhum cartão.
-- ════════════════════════════════════════════════════════════════════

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
        when s.stage = 'arte_aprovar'  and s.adjust_request is not null     then 'ajuste_arte'
        when s.stage = 'arte_aprovar'  and s.art_url is null and s.art_path is null then 'arte'
        when s.stage = 'ideia' and s.status = 'novo' and s.analyzed_at is not null
             and (s.sketch_reels is null or s.sketch_carrossel is null)     then 'esbocos'
      end as tarefa) t
    where t.tarefa is not null
    order by case t.tarefa when 'ajuste_texto' then 1 when 'ajuste_arte' then 2 when 'texto' then 3 when 'arte' then 4 else 5 end,
             (s.origin = 'radar') desc,
             r.radar_date desc nulls last,
             s.stage_changed_at;
end $$;

revoke all on function public.salvos_queue(text) from public;
grant execute on function public.salvos_queue(text) to anon, authenticated;

-- Conferência: o que a fila tem agora, por tipo de trabalho.
select t.tarefa, count(*) as cartoes
from public.salvos_ideias s
cross join lateral (select case
    when s.stage = 'quero_fazer'                                        then '1. texto'
    when s.stage = 'texto_aprovar' and s.adjust_request is not null     then '1. ajuste de texto'
    when s.stage = 'arte_aprovar'  and s.adjust_request is not null     then '1. ajuste de arte'
    when s.stage = 'arte_aprovar'  and s.art_url is null and s.art_path is null then '1. arte'
    when s.stage = 'ideia' and s.status = 'novo' and s.analyzed_at is not null
         and (s.sketch_reels is null or s.sketch_carrossel is null)     then '2. esboços'
  end as tarefa) t
where t.tarefa is not null
group by t.tarefa order by 1;
