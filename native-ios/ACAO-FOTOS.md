# Ação do Photomark no Fotos — em desenvolvimento

## Objetivo

Oferecer na folha de compartilhamento do Fotos uma ação para selecionar um perfil e criar uma cópia com carimbo. Preservar o arquivo de origem e associar a cópia ao perfil e aos destinos permitidos na identidade atual. Informações ausentes na foto, como data ou coordenadas, não podem ser inventadas.

## Estado e limite de assinatura

`SharedPhotoIntake` prepara uma cópia protegida e validada por SHA-256, publica o pedido somente após concluir a cópia e exige o grupo exclusivo `group.br.com.momentra.camera`. O alvo de extensão, o seletor de perfil e a revisão/importação no aplicativo estão implementados em desenvolvimento. A ação ainda não foi validada no iPhone nem com um perfil de assinatura compatível e não deve ser anunciada como funcional ou distribuída até que todo o fluxo e o provisionamento sejam validados.

O perfil de provisionamento existente contém grupos, mas a inspeção local não encontrou um grupo identificado como Photomark ou Momentra. Isso não demonstra a quem pertencem os grupos. Não os reutilizar para fotos, perfis ou credenciais sem comprovar isolamento e autorização. Ainda é necessário obter e validar um perfil compatível com um grupo exclusivo para o app e para a nova extensão, sem alterar a identidade da instalação existente.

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
