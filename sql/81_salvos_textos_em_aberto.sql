-- ════════════════════════════════════════════════════════════════════
-- 81 · SALVOS E CALENDÁRIO: LER OS TEXTOS EM ABERTO
-- Rodar no SQL Editor do Supabase. Pode rodar de novo. Não muda nenhum dado.
--
-- Para que serve: quando uma regra de escrita muda (como a de 09/12/2026,
-- "todo Reels e todo carrossel termina em isca"), o motor precisa reler os
-- textos que já estão escritos e ainda não foram postados. Até aqui ele só
-- enxergava o texto de um cartão quando havia tarefa para ele na fila.
--
-- A função devolve os cartões que já têm texto e ainda não foram postados
-- (Texto para aprovar, Para gravar, Arte ou vídeo para aprovar e Pronto),
-- dos Salvos e do Calendário. Usa o mesmo token do motor. Só leitura.
-- ════════════════════════════════════════════════════════════════════

create or replace function public.salvos_textos(p_token text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
begin
  perform public.salvos_check_token(p_token);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', s.id, 'origem', s.origin, 'destino', s.destino, 'etapa', s.stage,
      'formato', s.chosen_format, 'postar_em', s.post_date, 'titulo', s.idea_title,
      'final_text', s.final_text, 'caption', s.caption, 'motor_note', s.motor_note,
      'pasta', s.pasta, 'tem_arte', (s.art_url is not null or s.art_path is not null),
      'ajuste_pedido', s.adjust_request) order by s.post_date nulls last, s.stage_changed_at)
    from public.salvos_ideias s
    where s.stage in ('texto_aprovar', 'gravar', 'arte_aprovar', 'pronto')
      and s.final_text is not null), '[]'::jsonb);
end $$;

revoke all on function public.salvos_textos(text) from public;
grant execute on function public.salvos_textos(text) to anon, authenticated;

-- Conferência: quantos textos em aberto existem, por etapa.
select stage as etapa, count(*) as textos from public.salvos_ideias
where stage in ('texto_aprovar', 'gravar', 'arte_aprovar', 'pronto') and final_text is not null
group by stage order by 1;
