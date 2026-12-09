-- 78 · Marketing: calendário de dezembro/2026 e do recesso (gerado em 09/12/2026)
-- Entra no projeto "Marketing" (criado pelo sql/27). Rodar no SQL Editor do Supabase, depois do sql/77.
-- Pode rodar de novo: o grupo só entra se ainda não existir.
-- As peças estão na tela Calendário do sistema e em Marketing/calendario/CALENDARIO_2026-12_e_recesso.md.
do $$
declare v_proj uuid; v_mae uuid;
begin
  select id into v_proj from public.projects where name = 'Marketing' limit 1;
  if v_proj is null then
    raise exception 'Projeto Marketing não encontrado. Rode antes o sql/27_projeto_marketing.sql.';
  end if;

  if not exists (select 1 from public.tasks where project_id = v_proj and parent_task_id is null and title = 'Calendário de dezembro e recesso') then
    insert into public.tasks (title, description, project_id, start_date, due_date, estimate_minutes, priority, order_num)
    values ('Calendário de dezembro e recesso',
      'Direção nova da sessão com a Pri. 6 Reels de 11/12 a 19/12, 5 sequências de stories, 6 peças agendadas para o recesso (21/12 a 04/01). Tudo na tela Calendário do sistema.',
      v_proj, '2026-12-09', '2026-12-20', 480, 'alta', 10) returning id into v_mae;
    insert into public.tasks (title, description, project_id, parent_task_id, start_date, due_date, estimate_minutes, priority, order_num) values
      ('Rodar o sql/77 e conferir a tela Calendário',
       'Rodar sql/77_calendario_conteudo.sql no SQL Editor do Supabase. Depois abrir Calendário no menu do sistema e conferir as 17 peças e as datas.',
       v_proj, v_mae, '2026-12-09', '2026-12-10', 10, 'alta', 1),
      ('Gravar o Reels de 11/12: Você não precisa de mais prompts. Precisa de processo.',
       'Roteiro e legenda no cartão da tela Calendário e em Marketing/reels_processo_nao_prompt/TEXTO_e_LEGENDA.md. Subir os takes na pasta bruto e clicar em Já gravei.',
       v_proj, v_mae, '2026-12-09', '2026-12-10', 30, 'alta', 2),
      ('Gravar o Reels de 13/12: 3 coisas que eu faria no meu negócio antes de o ano acabar',
       'Roteiro e legenda no cartão da tela Calendário e em Marketing/reels_3_coisas_antes_do_ano_acabar/TEXTO_e_LEGENDA.md. Subir os takes na pasta bruto e clicar em Já gravei.',
       v_proj, v_mae, '2026-12-09', '2026-12-12', 30, 'alta', 3),
      ('Gravar o Reels de 14/12: Você contrataria alguém e repetiria a mesma explicação todos os dias?',
       'Roteiro e legenda no cartão da tela Calendário e em Marketing/reels_mesma_explicacao_todo_dia/TEXTO_e_LEGENDA.md. Subir os takes na pasta bruto e clicar em Já gravei.',
       v_proj, v_mae, '2026-12-09', '2026-12-13', 30, 'alta', 4),
      ('Gravar o Reels de 15/12: Foram 2 horas de sessão. Veja o que a minha mentorada recebe depois.',
       'Roteiro e legenda no cartão da tela Calendário e em Marketing/reels_o_que_a_mentorada_recebe/TEXTO_e_LEGENDA.md. Subir os takes na pasta bruto e clicar em Já gravei.',
       v_proj, v_mae, '2026-12-09', '2026-12-14', 30, 'alta', 5),
      ('Gravar o Reels de 17/12: Automatizar o caos não resolve o problema',
       'Roteiro e legenda no cartão da tela Calendário e em Marketing/reels_automatizar_o_caos/TEXTO_e_LEGENDA.md. Subir os takes na pasta bruto e clicar em Já gravei.',
       v_proj, v_mae, '2026-12-09', '2026-12-16', 30, 'alta', 6),
      ('Gravar o Reels de 19/12: Sua entrega termina quando você envia o arquivo?',
       'Roteiro e legenda no cartão da tela Calendário e em Marketing/reels_entrega_termina_no_arquivo/TEXTO_e_LEGENDA.md. Subir os takes na pasta bruto e clicar em Já gravei.',
       v_proj, v_mae, '2026-12-09', '2026-12-18', 30, 'alta', 7),
      ('Aprovar os 6 textos do recesso',
       'Estão em Texto para aprovar na tela Calendário (21/12 a 03/01). Aprovar ou pedir ajuste. Se for vídeo demais para gravar até 19/12, pedir para virar carrossel.',
       v_proj, v_mae, '2026-12-09', '2026-12-12', 30, 'alta', 8),
      ('Gravar os vídeos do recesso',
       'Depois de aprovar os textos do recesso. Último dia: 19/12.',
       v_proj, v_mae, '2026-12-12', '2026-12-19', 120, 'alta', 9),
      ('Agendar os posts do recesso no Instagram',
       'Peças de 21/12 a 03/01. Nos dias de recesso, só stories do dia a dia.',
       v_proj, v_mae, '2026-12-19', '2026-12-20', 30, 'media', 10),
      ('Confirmar as 3 coisas do Reels de 13/12 e o bônus da isca CLAUDE',
       'O roteiro traz uma sugestão. Trocar pelo que você faria de verdade no seu negócio.',
       v_proj, v_mae, '2026-12-09', '2026-12-11', 10, 'media', 11),
      ('Testar a isca ESTRUTURA antes de 19/12',
       'O material dos 7 sinais precisa estar pronto e a mensagem do direct testada antes de o Reels de 19/12 sair.',
       v_proj, v_mae, '2026-12-09', '2026-12-18', 30, 'media', 12),
      ('Pedir autorização dos depoimentos',
       'Salvar prints e vídeos em Marketing/depoimentos e a autorização de cada pessoa na pasta autorizacoes. Sem autorização, o depoimento não é publicado.',
       v_proj, v_mae, '2026-12-09', '2026-12-16', 20, 'media', 13),
      ('Reenviar o playbook-conteudo.zip ao claude.ai',
       'O playbook ganhou o posicionamento da sessão com a Pri. O zip está em Marketing/playbook-conteudo.zip.',
       v_proj, v_mae, '2026-12-09', '2026-12-12', 5, 'baixa', 14);
  end if;
end $$;
