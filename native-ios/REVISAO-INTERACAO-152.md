# Photomark · revisão de interação do build 152

A base é o build 151, com o registro de entrega em `c8a1823`. O código avaliado é `4456004`. O [guia adotado](../.agents/skills/apple-design/SKILL.md) é uma referência de interação de Emil Kowalski. As APIs do sistema e as decisões de navegação já aprovadas orientam a adaptação ao iPhone.

## Escopo

A varredura de 438 arquivos versionados abrangeu 397 fontes, testes, scripts e definições de automação e 41 arquivos de configuração. São 261 arquivos Swift, incluindo 163 do app, cinco de extensões e 93 de testes. Também entraram as interfaces do protótipo Scripting, o código dos serviços, o convite, o retorno ao app e a página de privacidade. A revisão manual se concentrou nos fluxos com gestos concorrentes, cálculos na rolagem, elementos repetidos, acessibilidade e conteúdo que excedia a tela.

As 53 imagens versionadas passaram na verificação de formato. As 50 referências de arquivo nos catálogos têm recurso correspondente. A abertura Titânio é lida diretamente da pasta LaunchArt. Os catálogos de ícone e do Fotos usam as variantes clara e escura e o PNG da flor, respectivamente. As duas imagens antigas sem referência direta foram preservadas.

A análise distingue o que é responsabilidade do componente e o que depende dos dados. Os botões de conexão empresarial já usam rótulos nativos. O mapa, a grade e os visualizadores têm filtros e fontes distintos. O índice da faixa contém posições, identificadores e datas. Nenhuma imagem é guardada nesse índice. Permanecem os contratos de titular, perfil, organização, autorização, armazenamento e envio.

## Correções e como verificar

| Superfície | Evidência anterior | Critério de aceitação |
| --- | --- | --- |
| Câmera e grade | Um arraste de 100 pt deslocava a grade em 76 pt. Um de 310 pt parava em 220 pt. | A grade acompanha o dedo em coordenadas fixas. Na câmera, arrastar para a direita traz a galeria pela esquerda. Inverter antes de soltar cancela. Na grade, a seleção bloqueia o gesto de saída. |
| Foto e informações | A imagem ampliava pelo centro e podia perder a ampliação quando o tamanho do visor mudava. O menu tinha duas ações de leitura de texto. | A foto abre inteira. A pinça usa o ponto inicial entre os dedos e o duplo toque usa o ponto tocado. Com zoom, arrastar move a foto. Sem zoom, subir mostra dados, descer fecha e o gesto horizontal continua a paginar. Uma ação de leitura. |
| Faixa inferior e mapa | Cada atualização de posição podia reconstruir a lista e procurar a seleção linearmente. | Ordenar uma vez por construção da faixa, consultar o índice no componente que rola e reconstruí-lo com a lista recebida. Manter datas iguais e ausentes em ordem estável, inclusive na troca de titular com a mesma contagem. |
| Controles | Feedback de toque longo implementado em caminhos separados. O seletor podia confirmar um gesto que já voltava. | Pressionar e soltar dispara só uma ação. Os limites continuam em 300 ms para compartilhar e 450 ms para o perfil. Testar liberação, inversão, cancelamento, controle indisponível e VoiceOver. |
| Acessibilidade | A reutilização de células exigia limpar ações e seleção. Estilos dependiam de arraste. | Reutilizar a célula sem a seleção do item anterior. Disponibilizar tom e cor por controle ajustável. Conferir contraste aumentado, movimento reduzido e transparência reduzida. |
| Páginas web | Com largura de 320 px e texto a 200%, convite e privacidade excediam a largura em 59 px e 15 px. | Zero excesso nas duas páginas. Convite e retorno com alvos de pelo menos 44 px. Conteúdo navegável por teclado. Um convite inválido devolve HTTP 400 com orientação e sem ação de abertura. |

## Reprodução e limites

- O comando `bash native-ios/scripts/test-profile-rules.sh` usa macOS, CoreLocation e SwiftPM. Inclui `CameraGallerySwipeTests`, perfil por localização e resolução de foto. A primeira compilação apontou a diferença de tipo entre a translação UIKit e a SwiftUI. A conversão preserva os dois eixos e possui teste de regressão.
- Os nove testes de movimento também passaram com SwiftPM no Windows. Outros 17 testes em funções independentes de UIKit e SwiftUI cobriram limites da prévia, seleção, quantidade de colunas, separação visual do perfil, calendário, atualização no fim da grade e entrada explícita da câmera bloqueada. Essas verificações usam os cálculos do app e não renderizam a tela.
- A verificação adicional com Swift 6.4.3 no Windows usou o arquivo de produção `GalleryMotion.swift`. Passaram 71.757 combinações de deslocamento em sete larguras, 36.750 combinações de zoom e 16 listas sintéticas, vazias ou com até 1.400 itens, em dois titulares. A grade não recebe fotos de teste.
- Para a faixa, 838 itens e 200 posições, com nove repetições em Swift otimizado, produziram a mesma soma de controle. Foram 249.400 cálculos de identificador e 167.800 de data no trecho anterior. O novo trecho calculou 838 de cada, incluindo a construção do índice. Essa comparação isola o trabalho da lista. A taxa de quadros e o tempo total da interface exigem o aparelho.
- O navegador Chrome Headless 160 validou três páginas em cinco configurações, mais cinco verificações de convite inválido. Larguras de 320, 393, 430 e 1.366 px, com repetição em 320 px a 200% de texto. Verificados foco, resposta à pressão, cancelamento ao sair, rolagem e movimento reduzido. Convite sintético e privacidade foram conferidos também nos endereços publicados. Os dois endereços publicados também foram testados com texto a 200% em cinco tamanhos, incluindo paisagem e cores forçadas. As imagens de referência em 320 e 393 px coincidiram com as capturas locais. O retorno autenticado foi simulado localmente.
- No iPhone, ainda cabe conferir a competição entre gestos de página e de zoom, a interrupção de pressão longa, a leitura de itens reutilizados no VoiceOver, a qualidade do movimento e as vibrações. Usar fotos sintéticas e repetir em duas larguras, com controles visíveis e ocultos. A validação de geometria não mede a resposta física.
