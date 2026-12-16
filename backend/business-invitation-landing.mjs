import { landingStyle, landingPolicy } from './landing-style.mjs';

/** Public landing page contains only opaque invitation IDs, never credentials. */
export function invitationLanding(request) {
  const headers = { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store',
    'referrer-policy': 'no-referrer', 'x-content-type-options': 'nosniff',
    'content-security-policy': landingPolicy };
  if (request.method !== 'GET') return new Response('Método não permitido.', { status: 405, headers });
  function page(title, body, status) {
    const html = `<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title>${landingStyle}</head><body><main class="handoff">${body}</main></body></html>`;
    return new Response(html, { status, headers });
  }
  const url = new URL(request.url);
  const items = [...url.searchParams];
  const uuid = value => typeof value === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
  const org = url.searchParams.get('organization');
  const invitation = url.searchParams.get('invitation');
  if (items.length !== 2 || !uuid(org) || !uuid(invitation) || url.searchParams.getAll('organization').length !== 1 ||
      url.searchParams.getAll('invitation').length !== 1) {
    return page('Convite inválido', '<h1>Convite inválido</h1><p>Abra o link completo do e-mail de convite. Se o problema continuar, solicite um novo convite ao administrador da equipe.</p>', 400);
  }
  const target = `momentra://business/invite?organization=${org.toLowerCase()}&amp;invitation=${invitation.toLowerCase()}`;
  return page('Convite Photomark', `<h1>Convite para o Photomark</h1><p>Abra o aplicativo e entre com o e-mail que recebeu o convite para confirmar seu acesso.</p><a href="${target}">Abrir no Photomark</a><p>Se o aplicativo ainda não estiver instalado neste iPhone, solicite as instruções de instalação ao administrador da equipe.</p>`, 200);
}
