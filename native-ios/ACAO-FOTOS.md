# Ação do Photomark no Fotos — em desenvolvimento

## Objetivo

Oferecer na folha de compartilhamento do Fotos uma ação para selecionar um perfil e criar uma cópia com carimbo. Preservar o arquivo de origem e associar a cópia ao perfil e aos destinos permitidos na identidade atual. Informações ausentes na foto, como data ou coordenadas, não podem ser inventadas.

## Estado e limite de assinatura

`SharedPhotoIntake` prepara uma cópia protegida e validada por SHA-256, publica o pedido somente após concluir a cópia e exige o grupo exclusivo `group.br.com.momentra.camera`. O alvo de extensão, o seletor de perfil e a revisão/importação no aplicativo estão implementados em desenvolvimento. A ação ainda não foi validada no iPhone nem com um perfil de assinatura compatível e não deve ser anunciada como funcional ou distribuída até que todo o fluxo e o provisionamento sejam validados.

O perfil de provisionamento existente contém grupos, mas a inspeção local não encontrou um grupo identificado como Photomark ou Momentra. Isso não demonstra a quem pertencem os grupos. Não os reutilizar para fotos, perfis ou credenciais sem comprovar isolamento e autorização. Ainda é necessário obter e validar um perfil compatível com um grupo exclusivo para o app e para a nova extensão, sem alterar a identidade da instalação existente.

Em 2 de dezembro de 2026, a leitura dos dois arquivos `.mobileprovision` encontrados nos Downloads confirmou que nenhum deles declara `group.br.com.momentra.camera`. Essa leitura não prova que o serviço de assinatura seja incapaz de emitir outro perfil nem substitui a verificação de identidade, validade, dispositivo e extensões na assinatura final.

A candidata **0.1.85 (108)** foi compilada sem assinatura na execução [46797778420](https://github.com/Sagittaryuz/photomark/actions/runs/46797778420). A inspeção do IPA confirmou o bundle principal `br.com.momentra.camera`, a extensão `br.com.momentra.camera.photoaction`, o ponto `com.apple.ui-services` e a ativação para uma imagem. O SHA-256 desse IPA **sem assinatura** é `4ff92aaed9411ed5129d14d49f4c07b205788321687b61e741630327f49fd712`. Ele é apenas um artefato de desenvolvimento, não um instalador para o iPhone. A revisão funcional anterior passou em 344 testes nativos e 5 de interface no simulador; a validação da candidata continua em execução.

Uma revisão posterior incluiu o nome “Carimbar com Photomark” e o símbolo de sistema `camera.fill` na ação, usando `CFBundleSymbolName`, conforme a [documentação da Apple](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundleicons/cfbundleprimaryicon/cfbundlesymbolname). A compilação para aparelho, a inspeção do pacote e 344 testes nativos e 5 de interface no simulador passaram na execução [46801266006](https://github.com/Sagittaryuz/photomark/actions/runs/46801266006). Seu IPA **sem assinatura** tem SHA-256 `b6b86f790d4e8e295a3651b746b2ea5d1120fecb91d02ef3fb60564c11edb4d8`. A aparência e a presença da ação no Fotos ainda precisam ser verificadas no iPhone com assinatura compatível.

## Etapas restantes

1. Validar a extensão iOS Action, que recebe imagens pelo `NSItemProvider` e apresenta os perfis autorizados. Compartilhar somente dados necessários por um App Group efetivamente provisionado para ambos os processos.
2. Preparar o fluxo da cópia, preservando data e localização quando disponíveis, e vincular a captura ao perfil escolhido e à respectiva fila pessoal ou empresarial. Verificar novamente identidade e permissões da organização antes de enviar.
3. Não presumir que uma Action extension possa abrir automaticamente o app: a Apple restringe `NSExtensionContext.open` conforme o tipo de extensão. Definir a experiência de edição e confirmação de modo suportado pelo sistema.
4. Testar entrada, cancelamento, imagem sem metadados, falta de espaço, repetição, integridade, mudança de conta e indisponibilidade do grupo; verificar assinatura da extensão e atualização por cima da instalação no iPhone.

## Referências

- [Apple: Action extension](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/Action.html)
- [Apple: chaves de ativação de extensões](https://developer.apple.com/library/archive/documentation/General/Reference/InfoPlistKeyReference/Articles/AppExtensionKeys.html)
- [Apple: configurar App Groups](https://developer.apple.com/documentation/xcode/configuring-app-groups)
- [Apple: abertura de URL por extensão](https://developer.apple.com/documentation/foundation/nsextensioncontext/open(_:completionhandler:))
