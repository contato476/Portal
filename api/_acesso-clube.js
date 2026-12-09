// ════════════════════════════════════════════════════════════════════
// E-mail de acesso ao portal, enviado sozinho quando uma venda do Clube
// entra pelo Asaas. Usado só pelo api/asaas-webhook.js.
// (Arquivo com "_" no começo: a Vercel não cria um endereço para ele.)
//
// O QUE FAZ, EM ORDEM:
//   1. Procura o cadastro da compradora no portal (mn_membros), que o
//      banco acabou de criar junto com a venda.
//   2. Gera o link de primeiro acesso, o mesmo do botão "Gerar link de
//      acesso" do admin do portal. Se o e-mail já tiver login, gera o
//      link de nova senha.
//   3. Grava o login no cadastro (é isso que conclui o passo "Liberar o
//      portal e mandar o acesso" da jornada).
//   4. Envia o e-mail com o botão "Criar minha senha".
//   Se algo falhar, a venda continua registrada e nasce um aviso em
//   Novidades para mandar o link à mão.
//
// SEGREDOS (variáveis de ambiente na Vercel, nunca no código):
//   SUPABASE_SERVICE_ROLE_KEY  chave secreta do banco (gera o link)
//   RESEND_API_KEY             chave do serviço de envio de e-mail
// Opcional:
//   ACESSO_EMAIL_REMETENTE     padrão: Jenneffer Prazeres <contato@jpgestaodescomplicada.com>
// Sem as duas chaves, nada é enviado e o processo antigo (manual) segue valendo.
//
// LGPD: o e-mail e o nome da compradora passam pelo serviço de envio só
// para entregar o acesso. Nada disso vai para o log.
// ════════════════════════════════════════════════════════════════════

const SUPABASE_URL = 'https://jvtjhfganuuefswbnbrk.supabase.co';
const PORTAL = 'https://mentoria.jpgestaodescomplicada.com';
const RESEND_PADRAO = 'https://api.resend.com';
const REMETENTE_PADRAO = 'Jenneffer Prazeres <contato@jpgestaodescomplicada.com>';

export const ASSUNTO = 'Seu acesso ao Clube Mãos na IA';

// Troca os caracteres que têm significado em HTML, para o nome da pessoa
// nunca virar código dentro do e-mail.
export function escaparHtml(s) {
  return String(s ?? '').replace(/[&<>"']/g, (c) => (
    { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]
  ));
}

// "MARIA DA SILVA" -> "Maria"
export function primeiroNome(nome) {
  const p = String(nome ?? '').trim().split(/\s+/)[0] || '';
  return p ? p.charAt(0).toUpperCase() + p.slice(1).toLowerCase() : '';
}

// Monta o e-mail em duas versões: HTML (com botão) e texto puro.
export function montarEmail(nome, link) {
  const quem = primeiroNome(nome);
  const ola = quem ? `Olá, ${quem}!` : 'Olá!';
  const criar = `${PORTAL}/criar-acesso`;

  const text = [
    ola,
    '',
    'Seu pagamento foi confirmado e a sua vaga no Clube Mãos na IA está garantida.',
    '',
    'Para entrar no portal, crie a sua senha por este link:',
    link,
    '',
    `O link funciona uma vez e vale por 24 horas. Se passar do prazo, acesse ${criar} e peça um novo link com este mesmo e-mail.`,
    '',
    'Comece pelas aulas Comece por aqui e Configuração Inicial. O convite para o grupo do Clube eu envio em seguida, no contato que você informou na compra.',
    '',
    'Um abraço,',
    'Jenneffer Prazeres',
  ].join('\n');

  const p = 'margin:0 0 16px;font-size:16px;line-height:1.6;color:#242637';
  const html = `<!doctype html>
<html lang="pt-BR">
<body style="margin:0;padding:0;background:#F2F3F1;font-family:Arial,Helvetica,sans-serif">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F2F3F1;padding:32px 16px">
    <tr><td align="center">
      <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:16px">
        <tr><td style="padding:32px 32px 8px">
          <p style="margin:0 0 24px;font-size:13px;font-weight:bold;letter-spacing:2px;text-transform:uppercase;color:#00714A">Clube Mãos na IA</p>
          <p style="${p}">${escaparHtml(ola)}</p>
          <p style="${p}">Seu pagamento foi confirmado e a sua vaga no Clube Mãos na IA está garantida.</p>
          <p style="${p}">Para entrar no portal, crie a sua senha pelo botão abaixo:</p>
        </td></tr>
        <tr><td style="padding:8px 32px 24px">
          <a href="${escaparHtml(link)}" style="display:inline-block;background:#00d286;color:#242637;font-size:16px;font-weight:bold;text-decoration:none;padding:14px 28px;border-radius:12px">Criar minha senha</a>
        </td></tr>
        <tr><td style="padding:0 32px 32px">
          <p style="margin:0 0 16px;font-size:14px;line-height:1.6;color:#5b5d6b">O botão funciona uma vez e vale por 24 horas. Se passar do prazo, acesse <a href="${criar}" style="color:#00714A">${criar.replace('https://', '')}</a> e peça um novo link com este mesmo e-mail.</p>
          <p style="${p}">Comece pelas aulas <strong>Comece por aqui</strong> e <strong>Configuração Inicial</strong>. O convite para o grupo do Clube eu envio em seguida, no contato que você informou na compra.</p>
          <p style="margin:0;font-size:16px;line-height:1.6;color:#242637">Um abraço,<br>Jenneffer Prazeres</p>
        </td></tr>
      </table>
    </td></tr>
  </table>
</body>
</html>`;

  return { subject: ASSUNTO, html, text };
}

// ── Conversas com o banco, sempre com a chave secreta (só no servidor) ──
function cabecalhos(chave) {
  return { 'Content-Type': 'application/json', apikey: chave, Authorization: `Bearer ${chave}` };
}

async function buscarMembro(base, chave, email) {
  // "ilike" compara sem diferenciar maiúsculas. Nesse tipo de busca, % e *
  // significam "qualquer texto": e-mail com esses sinais não é aceito.
  // O _ significa "qualquer letra", então entra com barra para valer como texto.
  if (/[%*\\]/.test(email)) return null;
  const padrao = email.replace(/_/g, '\\_');
  const url = `${base}/rest/v1/mn_membros?select=id,nome,email,negocio,user_id`
    + `&email=ilike.${encodeURIComponent(padrao)}&arquivado_em=is.null&status=eq.ativa&limit=1`;
  const r = await fetch(url, { headers: cabecalhos(chave) });
  if (!r.ok) throw new Error(`cadastro do portal: banco respondeu ${r.status}`);
  const lista = await r.json();
  return Array.isArray(lista) && lista[0] ? lista[0] : null;
}

async function gerarLink(base, chave, tipo, membro) {
  const corpo = { type: tipo, email: membro.email };
  if (tipo === 'invite') corpo.data = { name: membro.nome, company: membro.negocio ?? '' };
  const r = await fetch(`${base}/auth/v1/admin/generate_link`, {
    method: 'POST', headers: cabecalhos(chave), body: JSON.stringify(corpo),
  });
  const j = await r.json().catch(() => ({}));
  return { ok: r.ok, status: r.status, j };
}

function jaTemLogin(resp) {
  const cod = resp.j?.error_code || resp.j?.code || '';
  const msg = resp.j?.msg || resp.j?.message || '';
  return cod === 'email_exists' || cod === 'user_already_exists'
    || /already (been )?registered|already exists/i.test(String(msg));
}

async function gravarLogin(base, chave, membroId, userId) {
  const r = await fetch(`${base}/rest/v1/mn_membros?id=eq.${encodeURIComponent(membroId)}`, {
    method: 'PATCH',
    headers: { ...cabecalhos(chave), Prefer: 'return=minimal' },
    body: JSON.stringify({ user_id: userId }),
  });
  if (!r.ok) throw new Error(`gravar login no cadastro: banco respondeu ${r.status}`);
}

async function enviarPeloResend(membro, link, idCompra) {
  const base = (process.env.RESEND_API_URL || RESEND_PADRAO).replace(/\/+$/, '');
  const { subject, html, text } = montarEmail(membro.nome, link);
  const r = await fetch(`${base}/emails`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${process.env.RESEND_API_KEY}`,
      // Mesmo pedido repetido não vira dois e-mails
      'Idempotency-Key': `acesso-clube-${idCompra}`,
    },
    body: JSON.stringify({
      from: process.env.ACESSO_EMAIL_REMETENTE || REMETENTE_PADRAO,
      to: [membro.email],
      subject, html, text,
    }),
  });
  if (!r.ok) throw new Error(`serviço de e-mail respondeu ${r.status}`);
}

// Aviso em Novidades quando o envio não deu certo, para o link ir à mão.
async function avisarFalha(base, chave, nome, motivo) {
  try {
    await fetch(`${base}/rest/v1/novidades`, {
      method: 'POST',
      headers: { ...cabecalhos(chave), Prefer: 'return=minimal' },
      body: JSON.stringify({
        origem: 'clube',
        source_id: crypto.randomUUID(),
        titulo: `E-mail de acesso não enviado · ${nome || 'compradora do Clube'}`,
        resumo: `${motivo} Gere o link de acesso no admin do portal e mande pelo WhatsApp.`,
        dados: {},
        link: null,
      }),
    });
  } catch { /* o aviso é um extra: se falhar, o log da Vercel já tem o motivo */ }
}

// Chamada pelo webhook depois de uma venda nova. Nunca lança erro: a venda
// já está gravada, e o Asaas não pode receber "falha" por causa do e-mail.
// Devolve um texto curto com o que aconteceu (vai para o log e para os testes).
export async function enviarAcessoClube({ email, nome, idCompra }) {
  const chave = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!chave || !process.env.RESEND_API_KEY) return 'desligado';
  const base = (process.env.SUPABASE_URL_TESTE || SUPABASE_URL).replace(/\/+$/, '');

  if (!email) {
    await avisarFalha(base, chave, nome, 'A compra veio do Asaas sem e-mail.');
    return 'sem_email';
  }

  try {
    const membro = await buscarMembro(base, chave, String(email).trim());
    if (!membro) {
      await avisarFalha(base, chave, nome, 'Não achei o cadastro dela no portal.');
      return 'sem_cadastro';
    }

    // Primeiro tenta o convite (cria o login). Se o e-mail já tem login,
    // gera o link de nova senha, que serve do mesmo jeito.
    let tipo = 'invite';
    let resp = await gerarLink(base, chave, 'invite', membro);
    if (!resp.ok && jaTemLogin(resp)) {
      tipo = 'recovery';
      resp = await gerarLink(base, chave, 'recovery', membro);
    }
    if (!resp.ok || !resp.j?.hashed_token || !resp.j?.id) {
      throw new Error(`gerar link (${tipo}): banco respondeu ${resp.status} ${resp.j?.error_code || ''}`.trim());
    }

    if (membro.user_id !== resp.j.id) await gravarLogin(base, chave, membro.id, resp.j.id);

    const link = `${PORTAL}/primeiro-acesso?token_hash=${encodeURIComponent(resp.j.hashed_token)}&type=${tipo}`;
    await enviarPeloResend(membro, link, idCompra);
    return 'enviado';
  } catch (e) {
    console.error('acesso-clube: e-mail de acesso não enviado:', e && e.message);
    await avisarFalha(base, chave, nome, 'O envio automático falhou.');
    return 'falhou';
  }
}
