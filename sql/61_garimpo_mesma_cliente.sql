-- 61. Garimpo das reuniões: duas evidências da mesma cliente com códigos diferentes
-- Rodar uma vez no SQL Editor do Supabase. Pode rodar de novo sem problema.
--
-- O que aconteceu: no lote 3 (02/12/2026), a reunião de 05/11 foi gravada com um
-- código de cliente novo, mas ela é da mesma cliente da reunião de 20/10
-- (controle de verba de marketing). Com dois códigos, a ideia aparece como se
-- duas clientes diferentes tivessem a mesma dor, e a força fica maior do que é.
--
-- Os códigos são embaralhados (não identificam ninguém): só servem para contar.

-- 1. Troca o código novo pelo código que a cliente já tinha.
update public.produtos_evidencias
   set client_ref = '4c57e9529fe96af6003c'
 where client_ref = '47bb932effdc96d3904b';

-- 2. Refaz a conta de clientes. O gatilho de contagem só roda ao inserir ou
--    apagar evidência, então aqui a conta é refeita à mão, só nas ideias que
--    têm evidência dessa cliente.
update public.produtos_ideias p
   set clients_count = (select count(distinct e.client_ref)
                          from public.produtos_evidencias e
                         where e.produto_id = p.id)
 where p.id in (select produto_id
                  from public.produtos_evidencias
                 where client_ref = '4c57e9529fe96af6003c');

-- 3. Conferência: deve mostrar as ideias dessa cliente, com a conta certa.
select p.title, p.meetings_count, p.clients_count
  from public.produtos_ideias p
 where p.id in (select produto_id
                  from public.produtos_evidencias
                 where client_ref = '4c57e9529fe96af6003c')
 order by p.title;
