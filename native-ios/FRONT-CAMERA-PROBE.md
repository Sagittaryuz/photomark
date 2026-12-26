# Candidata de diagnóstico da câmera frontal

Esta candidata isolada mede o formato ativo, os formatos frontais anunciados, o teto de saída e as dimensões solicitadas e recebidas na última captura frontal da sessão. Não muda a seleção de lente, formato ou zoom e não inclui imagem, EXIF, localização, identidade ou conta no relatório. Os valores ficam somente em memória até a pessoa copiar o texto.

É uma ferramenta de investigação, **não é a correção da resolução**. A versão 0.1.139 (165) foi publicada no atualizador privado a pedido do responsável para permitir a medição no iPhone. O resultado precisa ser comparado com o enquadramento e a resolução reais antes de escolher e publicar uma correção funcional.

Para a candidata experimental, `FRONT_CAMERA_PROBE` habilita o relatório em Ajustes → Sobre → Diagnóstico. Na versão funcional, não incluir a flag nem o código de diagnóstico transitório sem uma decisão de produto específica.

## Medição recebida do iPhone

Na captura relatada, a câmera frontal angular estava em 1,5× e 4:3. O formato ativo anunciava 4032 × 3024, a saída e a captura pediram essa dimensão, e o callback a confirmou com prioridade de qualidade. Entre os formatos da mesma câmera relatados, nenhum anunciou área de foto maior. Isso confirma as dimensões recebidas naquela captura, sem provar a resolução óptica efetiva do zoom ou as dimensões de todos os arquivos finais.

O relatório também lista uma câmera frontal ultra-angular com formato de vídeo quadrado e dimensão máxima de foto 4896 × 4896. É uma capacidade de outro dispositivo lógico, não uma captura comprovada nem evidência de que o enquadramento atual possa ser mantido. A [Apple](https://developer.apple.com/videos/play/wwdc2026/341/) identifica esse dispositivo como entrada para Center Stage e documenta ajustes próprios de formato e proporção; sua [orientação para alta resolução](https://developer.apple.com/videos/play/wwdc2026/304/) descreve captura de 18 MP e processamento diferido. Antes de adotá-lo, comprovar no iPhone o enquadramento, a resolução recebida e final e a preservação da política de armazenamento; o [proxy diferido](https://developer.apple.com/documentation/avfoundation/avcapturedeferredphotoproxy) interage com a biblioteca Fotos.

A função real de seleção e o recorte 4:3 foram exercitados no PH315 com as dimensões relatadas e em ambas as orientações; passaram. O fluxo da câmera não foi modificado nem uma nova versão funcional publicada com base apenas nesta medição.

## Comparação isolada publicada para diagnóstico

A candidata 0.1.140 (166) acrescenta, somente ao diagnóstico, uma comparação iniciada pela pessoa. A sessão normal é pausada, mantendo seu perfil e sua configuração. Uma sessão independente captura a referência angular e tenta um formato Center Stage 4:3 com o maior tamanho anunciado e zoom calculado a partir do campo de visão. As fotos de teste ficam em memória, sem chamada ao Fotos, ao journal ou à nuvem; apenas miniaturas temporárias e números são exibidos. Ao encerrar, cancelar ou perder o primeiro plano, a sessão de teste é interrompida e a câmera normal é retomada quando apropriado.

O teste pede entrega direta sem PhotoKit e relata dimensões pedidas, resolvidas e do arquivo recebido. O valor após recorte 4:3 é calculado; ele não é confirmação de uma exportação nem garante pixels ópticos independentes. A equivalência geométrica estimada precisa de comparação de cena fixa no iPhone e não comprova alinhamento real, resolução útil ou armazenamento final. Se 18 MP só chegar como proxy diferido, é necessário estudar como preservar as opções de armazenamento e obter autorização apropriada antes de adotá-lo.

Esta candidata é experimental: compilar e testar não a transforma numa correção funcional nem autoriza afirmar que 18 MP funciona. A publicação funcional depende da confirmação física de enquadramento, dimensão final, fluxo de armazenamento e regressões.

A versão de diagnóstico [0.1.140 (166)](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.140-build166) foi disponibilizada no atualizador privado. O código do aplicativo é `c9b68c41960f486e3ee369a7af57afb3aea45886`; o empacotamento do CircleCI acrescentou apenas uma etapa de artefato na configuração de CI, no commit `15b29f836dc8033bf1feefd4decb2050b16e5172`. A execução de código no CircleCI e a compilação de aparelho pelo GitHub Actions passaram, com 119 testes Swift; o simulador não foi usado. O IPA assinado foi confrontado com o candidato e a versão 165 quanto a identidade, permissões, recursos e código. O instalador foi testado localmente com a release publicada, manifesto, nove intervalos e SHA-256 completo; a rota de produção recusou acesso anônimo. A consulta autenticada à versão 166 e a comparação física ainda precisam ser verificadas no iPhone.
