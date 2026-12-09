// ════════════════════════════════════════════════════════════════════
// Lista os links de pagamento do Asaas e, se você pedir, define a página
// de obrigada dos links do Clube (anual e semestral).
//
// Roda no SEU computador, uma vez. A chave de API é pedida na hora e não
// aparece na tela, não é gravada em arquivo e não vai para conversa nenhuma.
//
// COMO USAR (no terminal, dentro da pasta "Meu sistema"):
//   node scripts/asaas-links.mjs            → só lista e escreve o SQL pronto
//   node scripts/asaas-links.mjs obrigada   → lista e define o redirecionamento
//
// Documentação conferida em 11/11/2026:
//   https://docs.asaas.com/reference/listar-links-de-pagamentos
//   https://docs.asaas.com/reference/atualizar-um-link-de-pagamentos
//   https://docs.asaas.com/docs/redirecionamento-apos-o-pagamento
// ════════════════════════════════════════════════════════════════════

import readline from 'node:readline';

const API = (process.env.ASAAS_API_URL || 'https://api.asaas.com/v3').replace(/\/+$/, '');
const OBRIGADA = 'https://maosnaia.jpgestaodescomplicada.com/clube/obrigada';
const LIBERAR_EM = '2026-12-01';

// Os dois links da Black, reconhecidos pelo final do endereço (lib/links.ts do site)
const LINKS_BLACK = {
  zh8qq14izzcf40xo: 'Clube Black · Pix à vista',
  ocapcz9uo57yxplt: 'Clube Black · Cartão parcelado',
};

// Links do Clube desde 08/12/2026 (sql/75): reconhecidos pelo NOME do link
// no Asaas. O nome precisa ter "Clube" e "anual" ou "semestral".
// O plano diz quantos meses de acesso a compra dá no portal.
const PLANOS = {
  anual:     { plano: 'clube_anual',     meses: 12, rotulo: 'Clube anual' },
  semestral: { plano: 'clube_semestral', meses: 6,  rotulo: 'Clube semestral' },
};
const FORMAS = { PIX: 'Pix à vista', CREDIT_CARD: 'Cartão parcelado', BOLETO: 'Boleto', UNDEFINED: 'Pix ou cartão' };

// Devolve o plano do link, ou null se o link não é do Clube novo.
export function planoDoLink(l) {
  const nome = String(l.name || '').toLowerCase();
  if (!nome.includes('clube') || nome.includes('black')) return null;
  if (nome.includes('semestral')) return PLANOS.semestral;
  if (nome.includes('anual')) return PLANOS.anual;
  return null;
}

// Pergunta no terminal. Com "oculto", o que você digita ou cola não aparece.
function perguntar(pergunta, oculto = false) {
  if (!oculto) {
    return new Promise((resolve) => {
      const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
      rl.question(pergunta, (r) => { rl.close(); resolve(r.trim()); });
    });
  }
  // Modo oculto: lemos tecla por tecla ("modo cru"), sem mostrar nada,
  // até chegar o Enter. Colar funciona: o texto chega de uma vez.
  return new Promise((resolve) => {
    const entrada = process.stdin;
    console.log(pergunta);
    console.log('(cole com Ctrl+V ou botão direito; nada vai aparecer, é assim mesmo. Depois aperte Enter)');
    let texto = '';
    if (entrada.isTTY) entrada.setRawMode(true);
    entrada.resume();
    entrada.setEncoding('utf8');
    const aoDigitar = (pedaco) => {
      for (const c of pedaco) {
        if (c === '\u0003') { // Ctrl+C: sair
          if (entrada.isTTY) entrada.setRawMode(false);
          console.log('\nCancelado.');
          process.exit(1);
        } else if (c === '\r' || c === '\n') {
          if (!texto.trim()) continue; // Enter sem nada colado: continua esperando
          entrada.off('data', aoDigitar);
          if (entrada.isTTY) entrada.setRawMode(false);
          entrada.pause();
          console.log(`Chave recebida (${texto.trim().length} caracteres).`);
          return resolve(texto.trim());
        } else if (c === '\u0008' || c === '\u007f') { // apagar
          texto = texto.slice(0, -1);
        } else if (c >= ' ') {
          texto += c;
        }
      }
    };
    entrada.on('data', aoDigitar);
  });
}

async function asaas(chave, caminho, opcoes = {}) {
  const r = await fetch(API + caminho, {
    ...opcoes,
    headers: {
      access_token: chave,
      'User-Agent': 'sistema-gestao/1.0',
      ...(opcoes.body ? { 'Content-Type': 'application/json' } : {}),
    },
  });
  const corpo = await r.json().catch(() => ({}));
  if (!r.ok) {
    const motivo = (corpo.errors || []).map((e) => e.description).join(' | ') || `status ${r.status}`;
    throw new Error(motivo);
  }
  return corpo;
}

const sqlTexto = (s) => "'" + String(s).replace(/'/g, "''") + "'";
const finalDoEndereco = (url) => String(url || '').split('/').filter(Boolean).pop() || '';

async function main() {
  const definirObrigada = process.argv[2] === 'obrigada';

  const chave = process.env.ASAAS_API_KEY
    || await perguntar('Cole a chave de API do Asaas:', true);
  if (!chave) { console.error('Sem chave, nada feito.'); process.exit(1); }

  // 1) Lista todos os links (de 100 em 100)
  const links = [];
  for (let offset = 0; ; offset += 100) {
    const pagina = await asaas(chave, `/paymentLinks?limit=100&offset=${offset}`);
    links.push(...(pagina.data || []));
    if (!pagina.hasMore) break;
  }
  if (!links.length) { console.log('Nenhum link de pagamento nesta conta.'); return; }

  console.log('\nLinks de pagamento da conta:\n');
  for (const l of links) {
    console.log(`  código ${l.id}  ·  ${l.name}  ·  R$ ${Number(l.value || 0).toFixed(2).replace('.', ',')}  ·  ${l.billingType}  ·  ${l.active ? 'ativo' : 'desativado'}`);
    console.log(`    ${l.url}`);
  }

  // 2) Escreve o SQL para cadastrar os links do Clube no sistema
  const linhas = [];
  for (const l of links) {
    // Colunas: código, nome, é teste?, dia de liberar, plano, meses de acesso.
    // Link de teste (R$ 5): se o nome disser "semestral" ou "anual", testa esse plano.
    const nomeBlack = LINKS_BLACK[finalDoEndereco(l.url)];
    const p = planoDoLink(l);
    if (Number(l.value) === 5) {
      const t = p || PLANOS.anual;
      linhas.push(`  (${sqlTexto(l.id)}, ${sqlTexto('Teste de R$ 5 · ' + l.name)}, true, null, '${t.plano}', ${t.meses})`);
    } else if (p) {
      const nome = p.rotulo + ' · ' + (FORMAS[l.billingType] || l.billingType);
      linhas.push(`  (${sqlTexto(l.id)}, ${sqlTexto(nome)}, false, null, '${p.plano}', ${p.meses})`);
    } else if (nomeBlack) {
      linhas.push(`  (${sqlTexto(l.id)}, ${sqlTexto(nomeBlack)}, false, '${LIBERAR_EM}', null, null)`);
    }
  }
  if (linhas.length) {
    console.log('\nCopie e rode no SQL Editor do Supabase (banco do sistema), depois do sql/75:\n');
    console.log('insert into public.clube_links_asaas (link_id, nome, teste, liberar_em, plano, meses) values');
    console.log(linhas.join(',\n'));
    console.log('on conflict (link_id) do update set nome = excluded.nome, plano = excluded.plano, meses = excluded.meses;\n');
  } else {
    console.log('\nNão reconheci nenhum link do Clube nem um link de R$ 5. O nome do link precisa ter "Clube" e "anual" ou "semestral". Confira a lista acima.\n');
  }

  // 3) Página de obrigada (só se você pediu)
  if (!definirObrigada) {
    console.log('Para definir a página de obrigada nos links do Clube: node scripts/asaas-links.mjs obrigada\n');
    return;
  }
  const alvos = links.filter((l) => l.active && planoDoLink(l));
  if (!alvos.length) { console.log('Não achei links ativos do Clube (anual ou semestral) para definir a página de obrigada.'); return; }

  console.log(`Vou definir que, depois do pagamento, a pessoa vai para:\n  ${OBRIGADA}\nnos links:`);
  alvos.forEach((l) => console.log(`  · ${l.name} (${l.id})`));
  const ok = await perguntar('Confirma? Digite sim e aperte Enter: ');
  if (ok.toLowerCase() !== 'sim') { console.log('Cancelado. Nada foi alterado.'); return; }

  for (const l of alvos) {
    try {
      await asaas(chave, `/paymentLinks/${encodeURIComponent(l.id)}`, {
        method: 'PUT',
        body: JSON.stringify({ callback: { successUrl: OBRIGADA, autoRedirect: true } }),
      });
      console.log(`  feito: ${l.name}`);
    } catch (e) {
      console.log(`  NÃO deu em ${l.name}: ${e.message}`);
      console.log('  (o Asaas só aceita endereço do site cadastrado em Configurações da conta > Informações)');
    }
  }
}

// Só roda quando chamado direto no terminal (não quando um teste importa o arquivo)
if (process.argv[1] && process.argv[1].replace(/\\/g, '/').endsWith('scripts/asaas-links.mjs')) {
  main().catch((e) => { console.error('Erro:', e.message); process.exitCode = 1; });
}
