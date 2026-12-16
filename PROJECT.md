# Photomark

## Identificação

O app distribuído é o projeto SwiftUI de [native-ios](native-ios/GUIA-DE-DESENVOLVIMENTO.md). O esquema interno é Momentra. A raiz também guarda o protótipo Scripting. O site institucional e o instalador têm ciclos de publicação próprios.

O padrão de desenvolvimento adotado para esta revisão é [v1.5.0, revisão 56f46c2](https://github.com/Sagittaryuz/development-standards/tree/56f46c241d84b5084500470c0d029b1f152f255d). A revisão respeita o aplicativo existente e o [inventário de componentes](native-ios/INVENTARIO-COMPONENTES.md).

## Interface e operação

A skill [apple-design](.agents/skills/apple-design/SKILL.md) de Emil Kowalski fica no escopo do repositório. A [fonte fixada](https://github.com/emilkowalski/skills/tree/8660acef2380863cd8a6f40febd208e4f396d0d2/skills/apple-design), a [licença MIT](.agents/licenses/apple-design-MIT.txt) e o [registro da versão](skills-lock.json) ficam fora do pacote iOS. O arquivo de atributos fixa LF para a skill, a licença e o registro da versão. Com a conversão automática do Git no Windows, o guia ganhava 291 bytes e falhava na conferência do hash. Os exemplos de CSS e JavaScript orientam o comportamento. No app, use as APIs do SwiftUI e do UIKit.

O GitHub mantém o código e a validação. A entrega assinada usa o atualizador privado do iPhone. A API empresarial roda na Cloudflare. Alterações apenas no app dispensam publicação do Worker. Preserve a configuração que desabilita deploy automático na Vercel e mantenha os dados privados fora do Git.

## Decisões

- A retomada normal preserva a tela. O comando explícito de captura abre a câmera.
- Os controles continuam acessíveis durante a navegação. O gesto da câmera para a direita traz a galeria pela esquerda. Paginação, ampliação e informações da foto usam gestos distintos.
- Fotos e miniaturas continuam sujeitas ao titular, à organização, ao perfil e à versão do arquivo. A apresentação não concede acesso a uma captura.

## Verificação do Google Drive da organização em 16/12/2026

O Worker empresarial `cb28cc7b-eab6-4563-8025-0b5d06a89658`, código `95bf0d5`, recebeu 100% do tráfego, com os dez vínculos de ambiente preservados. A versão anterior para reversão é `d7886024-5c85-49c8-abcb-ea39ef95270a`. As 13 rotas privadas verificadas em produção recusaram solicitações sem autenticação. A interface pública e o Worker de retorno permanecem na revisão anterior.

Ao abrir Armazenamento, o app consulta `POST /v1/organizations/{id}/storage/google-drive/status` com corpo vazio. Só o titular ativo pode consultar o estado. O serviço valida a conta, a pasta, a pasta pai, as permissões de escrita e a lista de acesso antes de confirmar o destino. O cliente não fornece um caminho. A consulta não provisiona pastas nem seleciona um provedor.

Para testar reconexões, mantenha uma transação de leitura da galeria aberta e selecione o mesmo Drive em paralelo. Exija sucesso sem gravação na organização. Verifique em separado a troca de provedor, que ainda precisa de confirmação e de uma gravação. A reprodução fica em `backend/business-firestore.emulator.test.mjs`.

## Entrega web anterior de 16/12/2026

A interface de convite e as páginas de retorno e privacidade usam o estilo comum de `backend/landing-style.mjs`. Atualize o hash da política de conteúdo se alterar a folha de estilo e execute os testes dos dois Workers. A integração do Scripting conserva o nome Momentra e a URL de retorno registrada.

| Worker Cloudflare | Versão publicada | Anterior para reversão |
| --- | --- | --- |
| Convite e serviço empresarial | `d7886024-5c85-49c8-abcb-ea39ef95270a` | `b4485487-35b7-445a-b3f3-c0b104cd6497` |
| Retorno e privacidade | `f187d4d1-b706-45e3-97d3-0fadfd62b0e1` | `58ffc7d5-2f00-49e6-a46f-71560ce17909` |

Ambas as versões receberam 100% do tráfego. Foram preservados os vínculos de ambiente. As nove rotas privadas consultadas recusaram acesso sem autenticação. O convite com identificadores de teste e a página de privacidade foram verificados em produção. O retorno com login foi testado apenas com uma sessão sintética local. Os critérios de interação e os limites da validação ficam na [revisão do build 152](native-ios/REVISAO-INTERACAO-152.md).

O site institucional usa outro repositório. A correção de largura e legenda da demonstração permanece em cópia local separada, sem publicação na hospedagem legada.
