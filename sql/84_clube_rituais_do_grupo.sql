-- ════════════════════════════════════════════════════════════════════
-- 84 · RITUAIS DO GRUPO DO CLUBE, DE 11/01 A 30/06/2027 · 11/12/2026
-- Rode este arquivo no SQL Editor do Supabase DO SISTEMA (jvtjhfganuuefswbnbrk),
-- DEPOIS do sql/83 (que cria as colunas data, grupo, mensagem e imagem_url).
-- Pode rodar mais de uma vez: dia que já tem ritual do Clube não é repetido.
--
-- O que faz: cria um lembrete por dia útil na coluna "Tarefas diárias",
-- com a etiqueta Clube, a mensagem pronta para copiar e a imagem do dia.
--   segunda  Novidade da semana
--   terça    Prática de 10 minutos
--   quarta   Dia de encontro (com a versão "aula da semana" logo abaixo)
--   quinta   Bastidor ou dúvida (as duas versões no mesmo lembrete)
--   sexta    Celebrações da semana
-- Mensagens aprovadas por ela em 11/12/2026. O que está entre colchetes
-- ela completa no dia, editando o lembrete antes de copiar.
-- Feriados entram também: no dia ela decide se envia ou tira da lista.
-- ════════════════════════════════════════════════════════════════════

with rituais (dia_semana, titulo, imagem_url, mensagem) as (
  values
  -- isodow: 1 = segunda ... 5 = sexta
  (1, 'Novidade da semana', 'assets/rituais/ritual-segunda.png',
$m$Bom dia, pessoal!

Novidade da semana: *[nome da novidade]*

[Áudio ou mini aula]

O que muda para o seu negócio: [uma ou duas frases].

Amanhã eu trago um pedido pronto para você testar isso em 10 minutos.$m$),

  (2, 'Prática de 10 minutos', 'assets/rituais/ritual-terca.png',
$m$Hoje é dia de prática.

Abra o Claude, copie o pedido abaixo e troque o que está entre colchetes pelo que é do seu negócio:

[pedido pronto]

Leva 10 minutos. Depois conte aqui o que ele entregou e o que você precisou ajustar.$m$),

  (3, 'Dia de encontro (ou aula da semana)', 'assets/rituais/ritual-quarta.png',
$m$Hoje tem encontro do Clube.

*[Masterclass ou Hot seat]: [tema]*
Às [horário], ao vivo.

Link da sala: [link]

A gravação fica no portal para quem não conseguir participar.


[SEMANA SEM ENCONTRO: apague o texto acima, use este e troque a imagem por assets/rituais/ritual-quarta-aula.png]

Nesta semana não tem encontro ao vivo, então a quarta é da aula gravada.

*[nome da aula]*, na trilha [nome da trilha], no portal.

[O que a pessoa aprende, em uma frase.]

Assistiu? Marque a aula como vista e conte aqui o que você vai aplicar.$m$),

  (4, 'Bastidor ou dúvida da semana', 'assets/rituais/ritual-quinta.png',
$m$Bastidor da semana: [o que você fez com o Claude no seu negócio e o que deu certo ou errado].

[OU, se for dia de dúvida, apague o texto acima e use este]

Dúvida da semana: *[pergunta que apareceu]*
[Sua resposta, curta.]

Tem alguma dúvida parada aí? Escreva aqui que eu respondo.$m$),

  (5, 'Celebrações da semana', 'assets/rituais/ritual-sexta.png',
$m$Sexta é dia de celebrar.

O que você fez com o Claude nesta semana? Vale a primeira tentativa, a tarefa que saiu das suas mãos e também o que não deu certo e ensinou alguma coisa.

Mostre aqui: texto, foto da tela ou áudio.$m$)
),
-- Todos os dias de 11/01 a 30/06/2027. O join abaixo fica só com os
-- dias úteis, porque só existem rituais de 1 (segunda) a 5 (sexta).
dias as (
  select d::date as dia
    from generate_series(date '2027-01-11', date '2027-06-30', interval '1 day') as d
)
insert into public.tarefas_diarias (titulo, data, grupo, mensagem, imagem_url, ordem)
select r.titulo, dias.dia, 'Clube', r.mensagem, r.imagem_url, 0
  from dias
  join rituais r on r.dia_semana = extract(isodow from dias.dia)
 where not exists (
         select 1 from public.tarefas_diarias t
          where t.data = dias.dia and t.grupo = 'Clube' and t.titulo = r.titulo
       )
 order by dias.dia;

-- Conferência: deve mostrar 123 lembretes, de 11/01/2027 a 30/06/2027
-- (25 segundas, 25 terças, 25 quartas, 24 quintas e 24 sextas).
select count(*) as lembretes, min(data) as primeiro, max(data) as ultimo
  from public.tarefas_diarias
 where grupo = 'Clube' and data between date '2027-01-11' and date '2027-06-30';
