/* ════════════════════════════════════════════════════════════════
   ANEXOS DAS TAREFAS (imagem e PDF)
   Usado pela janela de tarefa das telas Tarefas e Projetos.
   Banco: sql/66_tarefas_anexos.sql (tabela task_anexos, fila
   task_anexos_lixo e bucket privado 'tarefas-anexos').

   Como funciona:
   - Tarefa que já existe: o arquivo sobe na hora em que é escolhido.
   - Tarefa nova: ainda não há id para ligar o arquivo, então ele fica
     numa fila local (com miniatura) e sobe quando a tarefa é salva.
   - Três entradas: botão, arrastar para a janela e colar (Ctrl+V).
   - O arquivo nunca tem link público: a tela pede um link assinado,
     que vale por poucos minutos.

   A tela só precisa de:
     <div id="t-anexos-box" class="tsubs anx"></div>   dentro do modal
     anxAbrir(idDaTarefa ou null, {aoMudar})           ao abrir o modal
     anxEnviarPendentes(idNovo)                        depois de criar
     anxCarregarContagem()                             junto da carga
   ════════════════════════════════════════════════════════════════ */

const ANX_BUCKET = 'tarefas-anexos';
const ANX_MAX = 10 * 1024 * 1024;                 // 10 MB, igual ao limite do bucket
// tipo do arquivo => extensão. A extensão sai daqui, nunca do nome que veio.
const ANX_TIPOS = {
  'image/png':'png', 'image/jpeg':'jpg', 'image/webp':'webp',
  'image/gif':'gif', 'application/pdf':'pdf',
};
const ANX_LINK_SEGUNDOS = 600;                    // validade do link assinado

const ANX_ICO_CLIPE = '<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m21.44 11.05-9.19 9.19a6 6 0 0 1-8.49-8.49l8.57-8.57A4 4 0 1 1 18 8.84l-8.59 8.57a2 2 0 0 1-2.83-2.83l8.49-8.48"/></svg>';
const ANX_ICO_X = '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3 6h18"/><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6"/><path d="M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/></svg>';
const ANX_ICO_PDF = '<svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z"/><path d="M14 2v4a2 2 0 0 0 2 2h4"/><path d="M10 9H8"/><path d="M16 13H8"/><path d="M16 17H8"/></svg>';

// Estado da janela aberta no momento.
let _anx = {
  taskId: null,        // null = tarefa nova (arquivos ficam em "pendentes")
  itens: [],           // fichas já gravadas (task_anexos)
  links: {},           // {caminho: link assinado} das imagens, para a miniatura
  pendentes: [],       // [{file, nome, url}] aguardando a tarefa ser salva
  enviando: 0,         // quantos uploads estão em andamento
  aoMudar: null,       // a tela passa uma função para redesenhar os cartões
  semTabela: false,    // sql/66 ainda não rodou
};
let _anxContagem = {}; // {idDaTarefa: quantidade} para o clipe do cartão

// ──────────── CONTAGEM (clipe no cartão e na lista) ────────────
async function anxCarregarContagem(){
  const {data, error} = await sb.from('task_anexos').select('task_id');
  _anxContagem = {};
  if(error) return;    // sem a tabela (sql/66 não rodou) a tela segue sem o clipe
  (data||[]).forEach(r=>{ _anxContagem[r.task_id] = (_anxContagem[r.task_id]||0) + 1 });
}

function anxSelo(taskId){
  const n = _anxContagem[taskId];
  if(!n) return '';
  const txt = n + (n===1 ? ' anexo' : ' anexos');
  return `<span class="anx-selo" title="${txt}" aria-label="${txt}">${ANX_ICO_CLIPE}${n}</span>`;
}

// ──────────── ABRIR NA JANELA ────────────
function anxAbrir(taskId, opts){
  _anx.pendentes.forEach(p=>URL.revokeObjectURL(p.url));   // solta as miniaturas da vez anterior
  _anx = {taskId: taskId||null, itens:[], links:{}, pendentes:[], enviando:0,
          aoMudar: (opts && opts.aoMudar) || null, semTabela:false};
  anxDesenhar();
  if(taskId) anxCarregar(taskId);
  anxVarrerLixo();
}

async function anxCarregar(taskId){
  const {data, error} = await sb.from('task_anexos').select('*').eq('task_id', taskId).order('created_at');
  if(_anx.taskId !== taskId) return;          // a janela já mudou de tarefa
  if(error){
    _anx.semTabela = isMissingTable(error);
    if(!_anx.semTabela) showToast('Não foi possível carregar os anexos. Tente abrir a tarefa de novo.', true);
    anxDesenhar();
    return;
  }
  _anx.itens = data||[];
  const imagens = _anx.itens.filter(a=>a.tipo!=='application/pdf').map(a=>a.caminho);
  if(imagens.length){
    const r = await sb.storage.from(ANX_BUCKET).createSignedUrls(imagens, ANX_LINK_SEGUNDOS);
    if(_anx.taskId !== taskId) return;
    (r.data||[]).forEach(l=>{ if(l.signedUrl) _anx.links[l.path] = l.signedUrl });
  }
  anxDesenhar();
}

// ──────────── DESENHO ────────────
function anxDesenhar(){
  const box = document.getElementById('t-anexos-box');
  if(!box) return;
  if(_anx.semTabela){
    box.innerHTML = `<div class="tsubs-hd"><span class="tsubs-title anx-tit">${ANX_ICO_CLIPE} Anexos</span></div>
      <div class="tsubs-vazio">Para anexar arquivos, rode antes o <b>sql/66_tarefas_anexos.sql</b> no SQL Editor do Supabase.</div>`;
    return;
  }
  const total = _anx.itens.length + _anx.pendentes.length;
  const gravados = _anx.itens.map(a=>{
    const pdf = a.tipo==='application/pdf';
    const quando = new Date(a.created_at).toLocaleDateString('pt-BR', {timeZone:'America/Sao_Paulo'});
    const nome = escapeHtml(a.nome);
    return `<div class="anx-item">
      <button type="button" class="anx-thumb" aria-label="Abrir ${nome}" title="${nome} · enviado em ${quando}" onclick="anxVer('${a.id}')">
        ${pdf ? `<span class="anx-pdf">${ANX_ICO_PDF}<b>PDF</b></span>`
              : (_anx.links[a.caminho] ? `<img src="${escapeHtml(_anx.links[a.caminho])}" alt="" loading="lazy">` : '<span class="anx-pdf"><b>imagem</b></span>')}
      </button>
      <div class="anx-rod">
        <span class="anx-nome" title="${nome}">${nome}</span>
        <button type="button" class="anx-x" aria-label="Excluir o anexo ${nome}" title="Excluir anexo" onclick="anxRemover('${a.id}')">${ANX_ICO_X}</button>
      </div>
    </div>`;
  }).join('');
  const naFila = _anx.pendentes.map((p,i)=>{
    const pdf = p.file.type==='application/pdf';
    const nome = escapeHtml(p.nome);
    return `<div class="anx-item">
      <div class="anx-thumb fila" title="${nome} · sobe quando você salvar a tarefa">
        ${pdf ? `<span class="anx-pdf">${ANX_ICO_PDF}<b>PDF</b></span>` : `<img src="${p.url}" alt="">`}
      </div>
      <div class="anx-rod">
        <span class="anx-nome" title="${nome}">${nome}</span>
        <button type="button" class="anx-x" aria-label="Tirar o anexo ${nome}" title="Tirar" onclick="anxTirarPendente(${i})">${ANX_ICO_X}</button>
      </div>
    </div>`;
  }).join('');

  box.innerHTML = `
    <div class="tsubs-hd">
      <span class="tsubs-title anx-tit">${ANX_ICO_CLIPE} Anexos</span>
      ${total ? `<span class="tsubs-count">${total}</span>` : ''}
    </div>
    ${total ? `<div class="anx-grade">${gravados}${naFila}</div>` : ''}
    ${_anx.enviando ? `<div class="anx-status" role="status">Enviando ${_anx.enviando} ${_anx.enviando===1?'arquivo':'arquivos'}...</div>` : ''}
    ${_anx.pendentes.length ? '<div class="anx-status">Os arquivos sobem quando você salvar a tarefa.</div>' : ''}
    <div class="anx-acoes">
      <button type="button" class="btn btn-ghost btn-sm anx-btn" onclick="document.getElementById('anx-input').click()">${ANX_ICO_CLIPE} Anexar arquivo</button>
      <input type="file" id="anx-input" multiple hidden accept="image/png,image/jpeg,image/webp,image/gif,application/pdf"
             onchange="anxEscolher(this.files); this.value=''">
      <span class="anx-dica">Ou arraste para cá, ou cole um print com Ctrl+V. Imagem ou PDF, até 10 MB cada.</span>
    </div>`;
}

// ──────────── ESCOLHER, COLAR, ARRASTAR ────────────
// Confere tipo e tamanho aqui para avisar na hora. Quem garante de
// verdade é o bucket (limite no servidor) e a tabela (check).
function anxEscolher(lista){
  if(_anx.semTabela){ showToast('Rode o sql/66_tarefas_anexos.sql no Supabase antes de anexar.', true); return }
  const bons = [];
  for(const f of Array.from(lista||[])){
    if(!ANX_TIPOS[f.type]){ showToast(`"${f.name}" não entra: só imagem (PNG, JPG, WEBP, GIF) ou PDF.`, true); continue }
    if(f.size > ANX_MAX){ showToast(`"${f.name}" passa de 10 MB. Reduza o arquivo e tente de novo.`, true); continue }
    if(!f.size){ showToast(`"${f.name}" está vazio.`, true); continue }
    bons.push(f);
  }
  if(!bons.length) return;
  if(_anx.taskId){
    bons.forEach(f=>anxEnviarAgora(_anx.taskId, f));
  } else {
    bons.forEach(f=>_anx.pendentes.push({file:f, nome:anxNomeExibido(f), url:URL.createObjectURL(f)}));
    anxDesenhar();
  }
}

// Print colado chega sempre como "image.png": troca por um nome com data e hora.
function anxNomeExibido(f){
  const nome = (f.name||'').trim();
  if(nome && !/^image\.(png|jpe?g|webp|gif)$/i.test(nome)) return nome.slice(0,200);
  const d = new Date(), p = n=>String(n).padStart(2,'0');
  return `print-${p(d.getDate())}-${p(d.getMonth()+1)}-${d.getFullYear()}-${p(d.getHours())}h${p(d.getMinutes())}m${p(d.getSeconds())}.${ANX_TIPOS[f.type]}`;
}

// Nome seguro para o caminho: sem acento, espaço, barra ou caractere especial.
function anxNomeLimpo(nome, tipo){
  const base = nome.replace(/\.[^.]*$/, '')
    .normalize('NFD').replace(/[̀-ͯ]/g, '')
    .replace(/[^a-zA-Z0-9_-]+/g, '-').replace(/^-+|-+$/g, '').slice(0,60) || 'arquivo';
  return base + '.' + ANX_TIPOS[tipo];
}

// ──────────── ENVIO ────────────
// Devolve true se deu certo. Primeiro sobe o arquivo, depois grava a
// ficha; se a ficha falhar, o arquivo é apagado para não ficar solto.
async function anxEnviar(taskId, file, nomeExibido){
  const nome = nomeExibido || anxNomeExibido(file);
  const caminho = `${taskId}/${crypto.randomUUID()}-${anxNomeLimpo(nome, file.type)}`;
  const up = await sb.storage.from(ANX_BUCKET).upload(caminho, file, {contentType:file.type, upsert:false});
  if(up.error) return false;
  const {error} = await sb.from('task_anexos').insert({task_id:taskId, caminho, nome, tipo:file.type, tamanho:file.size});
  if(error){
    await sb.storage.from(ANX_BUCKET).remove([caminho]);
    return false;
  }
  _anxContagem[taskId] = (_anxContagem[taskId]||0) + 1;
  return true;
}

async function anxEnviarAgora(taskId, file){
  _anx.enviando++; anxDesenhar();
  const ok = await anxEnviar(taskId, file);
  if(_anx.taskId === taskId){ _anx.enviando = Math.max(0, _anx.enviando-1) }
  if(!ok) showToast(`Não foi possível enviar "${file.name||'o arquivo'}". Confira a conexão e tente de novo.`, true);
  else showToast('Anexo enviado ✓');
  if(_anx.taskId === taskId) await anxCarregar(taskId);
  if(ok && _anx.aoMudar) _anx.aoMudar();
}

// Chamado pela tela logo depois de criar a tarefa. Devolve quantos falharam.
async function anxEnviarPendentes(taskId){
  const fila = _anx.pendentes;
  if(!fila.length) return 0;
  _anx.enviando = fila.length; _anx.pendentes = []; anxDesenhar();
  let falhas = 0;
  for(const p of fila){
    if(!(await anxEnviar(taskId, p.file, p.nome))) falhas++;
    URL.revokeObjectURL(p.url);
    _anx.enviando--; anxDesenhar();
  }
  return falhas;
}

function anxTirarPendente(i){
  const p = _anx.pendentes.splice(i,1)[0];
  if(p) URL.revokeObjectURL(p.url);
  anxDesenhar();
}

// ──────────── EXCLUIR ────────────
async function anxRemover(id){
  const a = _anx.itens.find(x=>x.id===id);
  if(!a) return;
  if(!confirm(`Excluir o anexo "${a.nome}"?\n\nO arquivo é apagado de vez.`)) return;
  // Apagar a ficha põe o caminho na fila (gatilho do sql/66); a varredura apaga o arquivo.
  const {error} = await sb.from('task_anexos').delete().eq('id', id);
  if(error){ showToast('Não foi possível excluir o anexo. Tente de novo.', true); return }
  _anxContagem[a.task_id] = Math.max(0, (_anxContagem[a.task_id]||1) - 1);
  showToast('Anexo excluído');
  await anxVarrerLixo();
  if(_anx.taskId === a.task_id) await anxCarregar(a.task_id);
  if(_anx.aoMudar) _anx.aoMudar();
}

// Apaga do armazenamento os arquivos cujas fichas já saíram do banco
// (anexo excluído ou tarefa excluída). Se falhar, a fila continua lá e
// a próxima abertura tenta de novo.
async function anxVarrerLixo(){
  const {data, error} = await sb.from('task_anexos_lixo').select('caminho').limit(100);
  if(error || !data || !data.length) return;
  const caminhos = data.map(r=>r.caminho);
  const rm = await sb.storage.from(ANX_BUCKET).remove(caminhos);
  if(rm.error) return;
  await sb.from('task_anexos_lixo').delete().in('caminho', caminhos);
}

// ──────────── VER ────────────
async function anxVer(id){
  const a = _anx.itens.find(x=>x.id===id);
  if(!a) return;
  if(a.tipo==='application/pdf'){
    // A aba é aberta antes de pedir o link: se abrisse depois, o
    // navegador trataria como pop-up e bloquearia.
    const aba = window.open('about:blank', '_blank');
    const {data, error} = await sb.storage.from(ANX_BUCKET).createSignedUrl(a.caminho, 60);
    if(error || !data){ if(aba) aba.close(); showToast('Não foi possível abrir o PDF. Tente de novo.', true); return }
    if(aba){ aba.opener = null; aba.location.href = data.signedUrl }
    else showToast('O navegador bloqueou a nova aba. Libere os pop-ups deste site.', true);
    return;
  }
  const {data, error} = await sb.storage.from(ANX_BUCKET).createSignedUrl(a.caminho, ANX_LINK_SEGUNDOS);
  if(error || !data){ showToast('Não foi possível abrir a imagem. Tente de novo.', true); return }
  anxLuzAbrir(a.nome, data.signedUrl);
}

// Imagem grande por cima da janela, sem sair da tela.
let _anxFocoAntes = null;
function anxLuzAbrir(nome, url){
  let luz = document.getElementById('anx-luz');
  if(!luz){
    luz = document.createElement('div');
    luz.id = 'anx-luz';
    luz.className = 'anx-luz';
    luz.setAttribute('role', 'dialog');
    luz.setAttribute('aria-modal', 'true');
    luz.addEventListener('click', e=>{ if(e.target===luz) anxLuzFechar() });
    document.body.appendChild(luz);
  }
  luz.setAttribute('aria-label', 'Anexo: '+nome);
  luz.innerHTML = `
    <div class="anx-luz-barra">
      <span class="anx-luz-nome">${escapeHtml(nome)}</span>
      <a class="btn btn-ghost btn-sm" href="${escapeHtml(url)}" target="_blank" rel="noopener noreferrer">Abrir em outra aba</a>
      <button type="button" class="btn btn-ghost btn-sm" id="anx-luz-fechar" onclick="anxLuzFechar()">Fechar</button>
    </div>
    <img src="${escapeHtml(url)}" alt="${escapeHtml(nome)}">`;
  _anxFocoAntes = document.activeElement;
  luz.classList.add('open');
  document.getElementById('anx-luz-fechar').focus();
}
function anxLuzFechar(){
  const luz = document.getElementById('anx-luz');
  if(!luz || !luz.classList.contains('open')) return false;
  luz.classList.remove('open');
  luz.innerHTML = '';
  if(_anxFocoAntes && _anxFocoAntes.focus) _anxFocoAntes.focus();
  return true;
}

// ──────────── COLAR E ARRASTAR (valem enquanto a janela está aberta) ────────────
function anxJanelaAberta(){
  const m = document.getElementById('modal-task');
  return !!(m && m.classList.contains('open') && document.getElementById('t-anexos-box'));
}
function anxTemArquivo(e){
  return !!(e.dataTransfer && Array.from(e.dataTransfer.types||[]).includes('Files'));
}

document.addEventListener('paste', e=>{
  if(!anxJanelaAberta()) return;
  const arquivos = e.clipboardData && e.clipboardData.files;
  if(!arquivos || !arquivos.length) return;   // texto colado segue o caminho normal
  e.preventDefault();
  anxEscolher(arquivos);
});
document.addEventListener('dragover', e=>{
  if(!anxJanelaAberta() || !anxTemArquivo(e)) return;
  e.preventDefault();
  document.getElementById('t-anexos-box').classList.add('solte');
});
document.addEventListener('dragleave', e=>{
  if(e.relatedTarget) return;                 // só quando o arquivo sai da página
  const box = document.getElementById('t-anexos-box');
  if(box) box.classList.remove('solte');
});
document.addEventListener('drop', e=>{
  if(!anxJanelaAberta() || !anxTemArquivo(e)) return;
  e.preventDefault();
  document.getElementById('t-anexos-box').classList.remove('solte');
  anxEscolher(e.dataTransfer.files);
});
document.addEventListener('keydown', e=>{
  if(e.key==='Escape' && anxLuzFechar()) e.stopPropagation();
}, true);
