# Photomark

## Identificação

O app distribuído é o projeto SwiftUI de [native-ios](native-ios/GUIA-DE-DESENVOLVIMENTO.md). O esquema interno é Momentra. A raiz também guarda o protótipo Scripting. O site institucional e o instalador têm ciclos de publicação próprios.

O padrão de desenvolvimento adotado para esta revisão é [v1.5.0, revisão 56f46c2](https://github.com/Sagittaryuz/development-standards/tree/56f46c241d84b5084500470c0d029b1f152f255d). A revisão respeita o aplicativo existente e o [inventário de componentes](native-ios/INVENTARIO-COMPONENTES.md).

## Interface e operação

A skill [apple-design](.agents/skills/apple-design/SKILL.md) de Emil Kowalski fica no escopo do repositório. A [fonte fixada](https://github.com/emilkowalski/skills/tree/8660acef2380863cd8a6f40febd208e4f396d0d2/skills/apple-design), a [licença MIT](.agents/licenses/apple-design-MIT.txt) e o [registro da versão](skills-lock.json) ficam fora do pacote iOS. Os exemplos de CSS e JavaScript orientam o comportamento. No app, use as APIs do SwiftUI e do UIKit.

O GitHub mantém o código e a validação. A entrega assinada usa o atualizador privado do iPhone. A API empresarial roda na Cloudflare. Alterações apenas no app dispensam publicação do Worker. Preserve a configuração que desabilita deploy automático na Vercel e mantenha os dados privados fora do Git.

## Decisões

- A retomada normal preserva a tela. O comando explícito de captura abre a câmera.
- Os controles continuam acessíveis durante a navegação. O gesto da câmera para a direita traz a galeria pela esquerda. Paginação, ampliação e informações da foto usam gestos distintos.
- Fotos e miniaturas continuam sujeitas ao titular, à organização, ao perfil e à versão do arquivo. A apresentação não concede acesso a uma captura.
