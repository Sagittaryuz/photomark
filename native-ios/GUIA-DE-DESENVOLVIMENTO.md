# Photomark iOS · Guia de desenvolvimento

### Coerência da galeria e do mapa · candidata 0.1.148 (174)

Uma captura só reúne cópias de nuvem quando o diário comprova o arquivo, provedor e conta; UUID ou nome isolado não estabelecem o vínculo. Perfis pessoais, organizações e fontes ambíguas permanecem separados. Favoritos anteriores inequívocos são mantidos; uma chave antiga ambígua permanece preservada, mas não é atribuída automaticamente a outro escopo. Os favoritos do acervo privado usam chave por titular, organização e arquivo e dependem de uma listagem autorizada.

Na câmera bloqueada e em novos vídeos, um GPS habilitado, válido e recente é congelado para a captura; o Padrão segue sem carimbo. O mapa inclui vídeos com localização registrada, mostra os estados de busca e de falha, atualiza o ponto removido do Fotos e nunca substitui uma posição ausente pela localização atual. O detalhe da foto utiliza a mesma localização indexada do mapa quando disponível. Os filtros continuam ativos entre abas e sinalizam perfil ou conta indisponíveis, permitindo limpeza explícita.

O indicador de cache informa arquivos e limite disponíveis neste aparelho. Uma cópia privada empresarial exige verificação online e não é autorização offline. Para reduzir solicitações simultâneas, aberturas concorrentes da mesma conta e organização compartilham apenas uma conferência de manifesto em andamento; um acesso posterior repete a verificação. A operação de armazenamento em lote informa os provedores que realmente suporta. Vídeos empresariais continuam fora da lista de fotos e do RDO; o envio preserva as mesmas regras e a reprodução depende da cópia local.

Os testes do projeto usam arquivos, contas e coordenadas sintéticos. A interface, o gesto, a nova gravação de vídeo e o comportamento de localização no iPhone físico continuam sujeitos à validação no aparelho; a execução de tarefas em segundo plano depende das janelas do iOS.

### Foto com localização em cópia alternativa · 0.1.147 (173)

O mapa escolhia uma cópia representativa antes de verificar se ela tinha coordenadas. Se essa cópia não estivesse localizada, outra cópia da mesma captura e perfil, já localizada e presente no filtro, podia ficar oculta. O mapa agora procura pontos entre os itens filtrados e só depois evita marcadores duplicados. Não transfere coordenadas de outra conta, outro perfil ou item fora do filtro; não altera arquivos ou metadados.

O teste sintético reproduz o defeito com cópia local localizada e cópia de nuvem sem localização, em ambas as ordens, e cobre seis capturas e conflito pessoal/empresarial. Uma foto sem coordenadas em qualquer fonte autorizada continua sem posição: o aplicativo não substitui o local de captura pela posição atual. As seis fotos relatadas pelo usuário ainda precisam ter a presença de metadados confirmada no aparelho; não há validação física nesta revisão.


### Filtros compartilhados da galeria · 0.1.146 (172)

Capturas, Mapa, Favoritos e Lixeira preservam a mesma seleção de data, origem, conta, situação de envio e perfil ao trocar de aba e ao reabrir a galeria. Limpar a data também permanece válido. O primeiro acesso continua em Hoje; quando Hoje está selecionado, o dia acompanha a data local ao passar da meia-noite. Uma data diferente de Hoje ou um intervalo escolhido permanece fixo. A preferência guarda apenas o escopo do perfil e o hash de conta, sem alterar autenticação, papéis, arquivos ou destinos de sincronização.

Testes sintéticos validam persistência, limpeza, virada de dia e separação de escopos. A interação nas quatro abas precisa de verificação no iPhone físico.

### Mapa e localização das capturas · 0.1.145 (171)

A versão 170 podia descartar a cópia com GPS ao escolher apenas um dos arquivos de uma captura. O índice agora consulta as variantes com perfil e origem comprovados; registros sem escopo não são associados apenas por UUID. Com Localização ativa, novas fotos guardam uma posição válida e recente no índice e nos metadados mesmo no Padrão sem carimbo. Se a posição não tiver sido registrada anteriormente, ela não é inferida da posição atual. O mapa enquadra as fotos do filtro ao abrir ou alterar o filtro; enquanto não há pontos, usa a posição atual apenas para centralizar a visualização. Uma navegação manual é respeitada até mudar o filtro.

Testes usam apenas coordenadas e capturas sintéticas; compilação e comportamento físico são evidências distintas. Coordenadas antigas sem registro permanecem indisponíveis até surgir uma fonte vinculada com localização.
### Mapa de capturas · 0.1.144 (170)

O índice anterior aguardava todas as consultas sequenciais antes de mostrar qualquer localização e podia ser cancelado ao atualizar a galeria. O mapa agora prioriza o filtro atual, publica coordenadas já disponíveis e continua as demais leituras com concorrência limitada. As consultas de nuvem buscam metadados, sem baixar originais. Falhas de leitura oferecem nova tentativa; coordenadas ausentes não são inventadas. O cache novo é separado por perfil, organização e origem/conta, e o índice antigo sem escopo é preservado sem ser reutilizado como prova de identidade.

O teste sintético reproduziu a ausência de um ponto conhecido durante uma consulta remota de 800 ms na versão anterior; o código corrigido o disponibilizou antes dessa consulta terminar. Os testes cobrem 783 itens históricos, filtros, cancelamento, resposta atrasada, isolamento de perfis/contas, falha e nova tentativa e reabertura do cache. O iOS pode limpar caches e limita a execução em segundo plano. A visualização, o toque e o desempenho no iPhone físico precisam de verificação no aparelho.

### Diagnóstico da câmera frontal · 0.1.139 (165)

A build de diagnóstico foi publicada a pedido no [atualizador privado](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.139-build165) a partir do commit `d00ab429cf0aa755e83c251c0ed0ab49ece8f4a9`. Ela não altera lente, formato ou zoom e não corrige ainda a resolução. Após uma captura frontal, o relatório numérico pode ser copiado em Ajustes → Sobre → Diagnóstico → Consultar câmera frontal; não inclui imagem, EXIF, localização ou conta. Detalhes e limites estão em [FRONT-CAMERA-PROBE.md](FRONT-CAMERA-PROBE.md).

Na revisão do pacote, 114 testes Swift/macOS passaram e a compilação para iPhone foi concluída; o simulador não foi usado. A assinatura, o conteúdo e o SHA-256 do IPA foram verificados e o instalador foi testado localmente com a release publicada. O responsável confirmou que a versão apareceu no atualizador e foi instalada no iPhone. O relatório físico recebido confirma 4032 × 3024 na captura testada; a análise e os limites da alternativa de maior resolução estão no documento de diagnóstico.

### Idioma e metadados da foto · candidata 0.1.138 (164)

A interface nativa e a câmera bloqueada usam localidade pt-BR; horários continuam no fuso do aparelho. Descrições de lente vindas do EXIF são adaptadas apenas para apresentação, preservando nomes desconhecidos e sem alterar os arquivos. Os formatos técnicos e marcas permanecem identificáveis. O CircleCI executa os testes sintéticos e compila o app sem assinatura; a candidata de distribuição continua usando a rota de release existente, que configura as integrações antes da assinatura.

### Vídeo empresarial · candidata 0.1.137 (163)

A captura empresarial congela perfil, titular, provedor e identidade do armazenamento antes de gravar. O MOV e a receita do carimbo ficam protegidos no aparelho; se a composição for interrompida, ela pode ser retomada com os dados da captura original. A fila usa envio resumível, valida a identidade em cada tentativa e só marca a captura como confirmada após conferência no destino. A cópia local do vídeo é preservada mesmo com a preferência de liberar espaço, até existir uma rota de reprodução e recuperação em nuvem verificada. O limite atual de envio é de 5 GiB por arquivo; arquivos maiores permanecem no aparelho com aviso. O agendamento em segundo plano depende do iOS. A lista e a leitura de fotos/RDO não incluem vídeos empresariais.

O app nativo em SwiftUI está no repositório `Sagittaryuz/photomark`. Confira a última tag estável, a revisão em `fix/owner-archive-layout-identity` e o diff local antes de alterar o código. Preserve trabalho em andamento com um worktree quando necessário. A linha anterior de integração é `feat/storage-integration`. O instalador fica em `fix/ota-download-recovery`, os testes adicionais em `qa/momentra-016-gallery` e o site institucional em `Sagittaryuz/photomark-site`.

## Construção e componentes

A câmera inicial e as opções gerais são as referências aprovadas. Nos painéis
internos, use a superfície arredondada de `GalleryControlSurface`, com Liquid
Glass no iOS 26 e material do sistema nas versões anteriores. Preserve as
funções, os gestos e a semântica acessível de cada controle ao reaplicar o estilo.
Se uma cadeia longa de modificadores SwiftUI impedir o compilador de inferir tipos, divida a tela em propriedades menores, preservando a ordem dos modificadores; confira as compilações de aparelho e Debug.

| Área | Código e recursos |
| --- | --- |
| Projeto Xcode | `project.yml` define fontes, dependências, versão e builds. `Configuration/` mantém identificadores e configurações declarativas. |
| Câmera | `CameraScreen.swift`, `CameraService.swift`, `CameraPreview.swift` e `MomentraCaptureExtension/` compartilham a prévia nativa. |
| Galeria | `UnifiedGallery.swift`, `GalleryItem.swift` e `GalleryGrid.swift` mantêm origens, filtros, quadrados, ordem, seleção e miniaturas. |
| Visualizador e editor | `MomentraGalleryDetail.swift`, `GalleryPhotoViewport.swift`, `GalleryDetailControls.swift` e `MomentraPhotoEditor.swift`. |
| Busca e compartilhamento | `GalleryContentSearch.swift`, `GallerySelectionControls.swift` e `GalleryQuickShare.swift`. |
| Contas, filas e arquivos | `CloudArchiveAccounts.swift`, `CloudArchiveJournal.swift`, `CloudArchiveDelivery.swift`, `GoogleDriveArchive.swift` e `OneDriveArchive.swift`. |
| Carimbo e perfis | `StampProfilesStore.swift`, `StampLayoutEditor.swift`, `PhotoProfileIndex.swift` e arquivos de renderização do carimbo em `Momentra/`. |
| Elementos visuais | `Momentra/Assets.xcassets` mantém ícones, marcas dos provedores, cores e imagens locais. O repositório do site mantém ilustrações, logos e estilos da landing page. |

As faixas horizontais de fotos no mapa e nos visualizadores usam `GalleryFilmstrip`: miniaturas de 40 × 44 pt, ordem cronológica, separadores por dia e data temporária durante o deslizamento. O mapa usa `PhotomarkMapStylePicker` e `PhotomarkMapSearchButton` também compartilhados com o mapa da câmera e o editor de localização. As funções de cada mapa e seus filtros continuam independentes.
O inventário de responsabilidades e os pontos que exigem verificação antes de consolidar código ficam em [INVENTARIO-COMPONENTES.md](INVENTARIO-COMPONENTES.md).

No macOS, gere o projeto Fotomarco a partir da definição versionada. A mudança de nome não altera o esquema interno Momentra, o produto Momentra.app, o bundle ID, os callbacks ou o contrato de distribuição do instalador privado.

```sh
cd native-ios
xcodegen generate
xcodebuild -project Fotomarco.xcodeproj -scheme Momentra -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' CODE_SIGNING_ALLOWED=NO test
```

O nome do simulador pode variar. Consulte `xcrun simctl list devices available` e use a mesma configuração ao comparar versões.

## Padrões de interface

- Use a identidade do Photomark. Fundo preto na galeria e no visualizador, amarelo como destaque, ícones já disponíveis e rótulos em português. Preserve as marcas de Google Drive e OneDrive.
- Reuse `GalleryControlSurface(rounded: true)` nas ações da galeria. Ícones ficam em superfícies redondas de pelo menos 44 pt. Ações de texto e grupos de botões usam cápsulas. Use Liquid Glass nativo onde estiver disponível e material padrão nas versões anteriores.
- Sobreponha os controles inferiores à grade para que o Liquid Glass refrate as miniaturas atrás deles. Reserve a altura dos controles como margem de rolagem para deixar a última fileira acessível.
- Preserve miniaturas quadradas e a foto inteira no visualizador inicial. Toque simples alterna os controles. Dois toques alternam a aproximação com controles ocultos. Pinça ajusta o zoom. O X da busca retorna à aba e aos filtros de origem.
- Escreva as datas das seções por extenso, seguidas de ` · ` e do dia da semana. No dia atual, mantenha também o prefixo `Hoje · `.
- Deslizar para baixo no visualizador fecha a mídia e volta à grade na mesma aba. Para voltar à câmera, feche a galeria pela própria grade.
- Tocar em Capturas, Favoritos ou Lixeira leva à fileira mais recente da aba, inclusive ao tocar novamente na aba ativa. Preserve os filtros aplicados.
- Na grade, arraste para a direita sobre as fotos ou para baixo pelo cabeçalho para voltar à câmera. Acompanhe o deslocamento em coordenadas fixas da janela. Respeite Reduzir Movimento e não dispare a ação se o usuário inverter ou cancelar o gesto.
- O painel de compartilhamento do iOS informa a conclusão da ação. Após conclusão sem erro, restaure a superfície de origem. No visualizador, mantenha a foto aberta e feche os painéis de compartilhamento. Na grade, encerre a seleção em lote e preserve a aba. Preserve o visualizador e a seleção em caso de cancelamento ou erro. Use a ação Copiar para verificar o retorno no simulador e teste extensões externas no iPhone.
- Em Editar vídeo, use o perfil associado à gravação e a mesma composição da exportação na prévia. Se o carimbo já estiver gravado em uma cópia local, reproduza essa cópia. Para aplicar um carimbo novo, preserve o original e exporte uma cópia interna.
- Na câmera, o toque simples na miniatura abre Capturas. O toque prolongado abre o painel do iOS com apenas o arquivo integral da foto exibida. A miniatura conserva a identidade do arquivo local ou da entrega verificada na nuvem.
- O seletor Foto/Vídeo usa a mesma folga nos quatro lados da cápsula. A pinça no visor ajusta o zoom de Foto e Vídeo sem abrir o leque. Mostre o zoom selecionado em amarelo, inclusive valores intermediários.
- Centralize o valor de zoom escolhido no eixo do obturador. Entre dois presets, o valor ocupa o slot do preset inferior e mantém os demais botões na ordem.
- Ao abrir o app ou voltar ao primeiro plano, consulte a versão publicada no instalador privado quando houver ativação. O botão do aviso e o botão em Sobre usam o mesmo fluxo autorizado de instalação do iOS.
- Estilos fotográficos ficam em Opções da câmera, no botão inferior. O botão e a opção Estilos ficam amarelos com um estilo ativo. Não há ícone de estilos no topo nem troca por deslizamento no visor. A abertura da Galeria por gesto continua.
- Preserve a tela ao retomar pelo seletor de apps. A abertura inicial e o comando explícito da câmera aguardam o perfil por pelo menos um segundo. Acima de um segundo, mostre o indicador enquanto aguarda. Se a localização necessária não for utilizável, inclusive ao atingir o prazo de oito segundos, avise e aguarde a confirmação para usar Pessoal sem carimbo.
- Na câmera, centralize a cápsula do perfil no botão de seleção e preserve sua posição. Altura visual fixa de 24 pt; a largura acompanha o nome até o limite seguro da área. Use uma linha com abreviação quando necessário, mantendo o nome completo disponível no VoiceOver e no seletor. Aplique o mesmo padrão na câmera bloqueada.
- Em bandejas, mantenha cabeçalho, botões e conteúdo em linhas separadas; cabeçalhos com ações não devem flutuar sobre a primeira linha de controles. Use os padrões de `PhotomarkControlMetrics`: alvos de 44 pt para ações equivalentes e a mesma tipografia de Voltar. Linhas de navegação equivalentes têm mínimo de 50 pt, com expansão quando o conteúdo exigir.
- Carimbos abre grande, admite a altura média e rola dentro da área abaixo do cabeçalho. Opções e o seletor Estilos conservam suas alturas compactas; não converta bandejas curtas em tela cheia para padronizá-las. Valide ambas as alturas de Carimbos e o acesso ao último controle.
- Na galeria, mantenha as dicas temporárias dentro da área medida do rodapé. No Editor Photomark, quebre o cabeçalho em duas linhas quando título e botões não couberem lado a lado.
- Perfis podem ter vários locais e raios em preferências locais; a localização é avaliada com o aplicativo aberto. Fora das áreas, use o perfil padrão escolhido ou retorne ao anterior. Não altere automaticamente com uma localização antiga ou imprecisa; uma escolha manual prevalece até sair da área.
- Em Capturas, mostre arquivos do Momentra e cópias do Fotos com vínculo confirmado pelo índice do aplicativo. Os filtros mudam a projeção da galeria. Itens com envio pendente mantêm as proteções do arquivo e da fila.
- Na galeria, pressionar uma foto por cerca de meio segundo inicia a seleção com retorno tátil; manter a pressão por mais tempo compartilha os itens selecionados. Arrastar depois da pressão seleciona um intervalo, e rolar normalmente não seleciona fotos. O retorno respeita as preferências de vibração.
- Reúna as cópias com a mesma identidade de captura e a mesma versão em uma miniatura. Use selos de origem no canto superior direito, com um por conta remota e selos distintos para arquivos do Momentra e do Fotos quando ambos estiverem presentes. Preserve a distinção entre original e cópia processada e limite a exclusão à cópia exibida.
- Durante o envio, mantenha a miniatura visível e mostre o progresso real no selo do respectivo destino. Só apresente o selo completo após a confirmação remota. Use a flor somente para o Fotos do iPhone. A cópia interna usa o ícone do aplicativo.
- Compartilhamento e arraste priorizam o arquivo integral local da mesma captura e variante, inclusive em filtros por nuvem. Geram uma cópia temporária independente do upload. Se a limpeza já começou, tentam o cache integral antes de baixar; miniaturas não são usadas para compartilhar. Quando resta só a entrada da nuvem, a cópia carimbada em cache só é usada se o comprovante local corresponder à conta, ao arquivo remoto e à integridade do JPEG.
- Em Capturas, mantenha a grade sem a faixa de capacidade. Preserve selos, progresso e avisos das contas. Nas abas com faixa, mostre a última capacidade válida enquanto a próxima consulta estiver em andamento.
- A lixeira local conserva o item por 30 dias. Use os dados reais do provedor para indicar a expiração de itens remotos.
- Em Capturas, arrastar para além da última fileira pede nova consulta do catálogo. Limite a um pedido por gesto e preserve a grade durante a atualização.

## Processamento e validação

- Siga o [plano de otimização](PLANO-DE-OTIMIZACAO.md) para medir o gargalo, comparar revisões e priorizar câmera, galeria, memória e uso sustentado.
- Mantenha captura e ajustes de lente na fila da sessão AVFoundation. Converta o ponto do toque pela camada de prévia. Mostre o marcador depois que foco ou exposição aceitar o ponto. Teste câmera frontal, traseira, troca de lente e o modo de captura bloqueada no iPhone.
- Descarregue codificação, mapa, miniaturas e persistência da interface. Reuse miniaturas por conta e revisão. Pesquise no Fotos pelos identificadores do Momentra quando a aba é Capturas. Evite percorrer o armazenamento inteiro para calcular o uso do volume.
- Use `GalleryThumbnailCache` para miniaturas. O cache usa o diretório Caches do iOS, com alvo de 12 MiB de memória e limites de 32 MiB e 400 arquivos no disco. As chaves locais incluem tamanho e modificação. As chaves remotas incluem conta, arquivo e revisão. O cache é descartável e separado das prévias offline que a fila de envio preserva.
- Use `CloudGalleryCatalog` para hidratar a grade com a última lista completa do Google Drive e do OneDrive, separada por conta, em Application Support. Consulte a rede em segundo plano quando a lista tiver pelo menos cinco minutos ou quando houver alteração confirmada. Preserve a última lista completa se uma das páginas falhar. Guarde apenas metadados e mantenha essa pasta fora dos backups do iOS.
- Guarde as prévias de visualização em cache privado excluído do backup. O visualizador pode mostrar a miniatura em cache enquanto carrega a imagem maior. Limite o cache de visualização a 128 MiB, 128 arquivos e 4 MiB por arquivo. Separe as imagens de nuvem por conta e revisão. Compartilhamento e edição continuam usando o arquivo integral.
- Ao voltar de uma foto sem alterações, conserve a grade e a posição; não volte a ler o catálogo nem recrie as células. Mudanças reais continuam a solicitar atualização em segundo plano. Sobreponha a tira de miniaturas e a ação de texto ao visualizador, sem reservar altura adicional para elas.
- Ao alternar entre Foto e Vídeo, aplique uma transição breve no visor e uma expansão e retração no seletor, sem bloquear toques e respeitando Reduzir Movimento.
- Carregue a prévia ampliada somente para a página ativa. Durante edição, permita uma renderização de prévia em curso e retenha apenas o ajuste pendente mais recente. A exportação usa o arquivo integral.
- Pause reconhecimento quando a superfície da câmera estiver oculta ou a gravação estiver em andamento. Ative sensores quando a função que os usa estiver visível e habilitada.
- Compilação para simulador, testes nativos e testes de interface são verificações distintas. Para analisar desempenho, compare a mesma versão de simulador, o mesmo lote de mídias e o mesmo gesto. Use Instruments em aparelho para medir memória, quadros atrasados, CPU e rede. Registre o que foi realmente observado.

## Marca e vibrações

A marca no cabeçalho centraliza o símbolo entre as partes do nome, usando a mesma fonte e linha de base; o espaçamento compensa a diferença de largura. Use Photomark nos textos do produto. O projeto Xcode chama-se Fotomarco. Identificadores, chaves de sessão, diretórios e formatos históricos permanecem compatíveis com dados existentes.

Em Configurações > Vibrações, os controles agrupam os retornos por ação. Zero desativa o retorno e Salvar aplica os valores; sair sem salvar descarta a edição. O foco da captura com a tela bloqueada recebe a preferência pelo contexto da câmera, sem alterar os grupos de armazenamento. Confirme no iPhone as intensidades percebidas e a prévia ao ajustar.

## Distribuição e recuperação

1. Gere o IPA no workflow `Validate native iOS draft` com `signing_candidate=true`. Valide a revisão, a versão, o build, o identificador, as extensões e as configurações de provedores.
2. Assine pela sessão autorizada do Signulous. Confira assinatura, identidade do pacote e integridade antes de publicar.
3. Envie os pacotes ao Drive privado e acrescente cada link, com build, commit e situação, em `Momentra - Links dos IPAs.md` na raiz do Meu Drive. Preserve as versões anteriores.
4. Publique pelo instalador privado existente. Confira o manifesto, o tamanho real, a retomada por intervalo, o SHA-256 do pacote entregue e a recusa de acesso anônimo. Só depois crie a tag estável `native-ios-vX.Y.Z` e confira o site em produção.
5. Para cada entrega relevante, atualize este guia e guarde um Git bundle verificável do app e do site no backup privado. O bundle do app deve preservar o desenvolvimento ativo, a revisão da distribuição, os testes de interface e as tags estáveis.

Para gerar o IPA sem simulador, use `signing_candidate=true`, `skip_simulator=true` e `device_only=false`. O modo `device_only` pula o empacotamento. Se faltar capacidade no executor padrão, isole a troca de executor em uma referência de CI, confira a versão do Xcode e compare o diff do código com o candidato antes de assinar.

Recupere um Git bundle com `git clone caminho.bundle Momentra` e selecione a branch necessária. Valide o pacote com `git bundle verify` e compare os hashes registrados. Mantenha no repositório os arquivos que podem ser reutilizados. Perfis de assinatura, credenciais, identificadores do aparelho e fotos pessoais ficam fora da documentação e dos backups de desenvolvimento.

O repositório é a origem do código. O Drive conserva documentação, recursos versionados, histórico e pacotes.

### Photomark 0.1.89: captura na tela bloqueada

Sem perfil confirmado, a extensão do iOS guarda a foto localmente sem carimbo, identidade ou destino de nuvem e sem abrir o app para desbloquear. Com contexto explicitamente autorizado, preserva a captura e o fluxo de armazenamento existentes. O sistema ainda controla acesso à câmera, à fototeca e à rede.

### Photomark 0.1.90: camera bloqueada e galeria

A extensao reaproveita a marca, a regua de zoom e a geometria da camera principal. O botao Galeria e o unico que solicita a abertura do app pelo sistema, com autenticacao quando necessaria; apos desbloquear, entra diretamente em Capturas. Nao mostra miniaturas de fotos anteriores na tela bloqueada. Sem perfil confirmado, nao atribui nem encaminha a foto.

A camera principal e a extensao usam o mesmo desenho de perfil em quatro quadros, a capsula centralizada e 6 pt mais baixa, preservando nomes completos em mais de uma linha.

### Photomark 0.1.91: ações em lote da galeria

Em Selecionar > Ações da galeria, Migrar mostra as contas de origem e destino e copia fotos integrais do Google Drive ao OneDrive ou vice-versa. Verifique a integridade de cada cópia e pule os arquivos comprovadamente iguais já presentes nas pastas do app no destino, mesmo se o nome tiver mudado. Não substitua arquivos conflitantes nem remova a origem. Excluir tudo do filtro só aparece em Capturas com uma conta pessoal explícita e catálogo disponível. Mostra conta, período e contagem, exige digitar EXCLUIR e envia apenas as cópias exibidas para a lixeira do provedor. As duas ações não atendem fotos de perfis organizacionais, desconhecidos ou com entrega pendente. A exclusão normal por seleção permanece separada.


### Photomark 0.1.92: fotos recentes locais

A miniatura da câmera é publicada depois da gravação atômica do original e antes do preparo de filas, mapa ou carimbo. Em Capturas, a primeira projeção usa a pasta interna, sem aguardar a consulta ao Fotos do iOS ou ao catálogo da nuvem. Os resultados subsequentes do Fotos ainda respeitam a versão da recarga e os filtros. A importação de capturas da tela bloqueada notifica câmera e galeria quando grava arquivos novos no app, inclusive sem destino de nuvem. Uma entrada indisponível durante a leitura local não invalida o restante da lista. Nada muda na retenção dos arquivos, no compartilhamento integral ou na verificação dos uploads.

Verificação em iPhone: com upload em andamento e depois sem rede, fotografar e abrir Capturas imediatamente; verificar que a foto aparece sem reabrir o app e que outra foto pode ser tirada normalmente. Repetir com duas capturas rápidas, com permissão de Fotos limitada/negada e com captura da tela bloqueada sem conta de nuvem.

### Photomark 0.1.93: busca visual

A busca analisa pixels, sem OCR ou correspondência com nome/carimbo. Reaproveita miniaturas; para arquivos exclusivamente remotos, solicita somente a miniatura ao provedor existente. As classificações e as cores ficam no cache protegido do app, separado por identidade e revisão. No iOS 27 com Apple Intelligence, o modelo local gera frases curtas que mantêm a cor e a ação ligadas ao próprio objeto. Nenhuma foto ou consulta é enviada a um serviço de IA. Fotos indisponíveis não são marcadas como analisadas.

Validar com Xcode 27 e no iPhone com Apple Intelligence: comparar a primeira análise com uma nova busca e com reabertura da galeria, além de testar fotos só na nuvem, modo avião, trator amarelo em fundo verde, caminhonete branca, pessoa realmente trabalhando e betoneiras paradas/em descarga.

### Photomark 0.1.94: fechamento durante a busca visual

A busca por frase pula os rótulos do Vision. Ao registrar a foto, a ausência de rótulos disparava uma leitura no mesmo dicionário que já estava aberto para escrita. Reproduzido como conflito fatal de acesso exclusivo em Swift. A mesclagem agora lê o valor anterior antes da escrita e preserva rótulos já salvos. O teste cobre 84 fotos sintéticas distribuídas por sete dias, a frase “homem trabalhando” e a reabertura do índice. Não é necessário apagar fotos nem limpar o cache.

### Photomark 0.1.95: gestos do botão de perfil

Na câmera principal, um toque avança para o próximo perfil na ordem do seletor, voltando ao primeiro no final. Se houver só um perfil, o toque não altera nada. Segurar abre o menu sem trocar de perfil, com retorno tátil ajustável em Vibrações. Ativação por localização e a proteção durante a captura são mantidas. O ícone, a cápsula e a câmera bloqueada não foram alterados.


### Photomark 0.1.96: retorno da camera e perfil inicial

Na abertura normal e ao retornar do segundo plano, a camera principal volta a Foto, lente traseira e zoom 1x. A fila da sessao configura a lente antes de liberar a captura e preserva fotos e gravacoes em finalizacao. Pausas breves do sistema que nao entram em segundo plano preservam as escolhas. O atalho explicito para Capturas na tela bloqueada continua funcionando.

A localizacao inicia antes da camera e reutiliza uma leitura recente (no maximo 10 segundos) que ja atenda ao limite de precisao. Cada area tem sua distancia calculada uma vez por decisao. Limites de precisao, sobreposicao e escolha manual nao mudam. A abertura de cerca de um segundo encaixa o simbolo de GPS na logomarca sobre o nome Photomark, sem avisos de espera do perfil. A camera e o GPS iniciam em paralelo; a tela nao espera indefinidamente a confirmacao. Sem localizacao confiavel, a pessoa pode escolher um perfil manualmente, e a captura nao recebe o perfil de outro local. Validar retorno de video/frontal/zoom, galeria, tela bloqueada, reducao de movimento, GPS demorado e preservacao dos arquivos no iPhone.

### Photomark 0.1.97: abertura adaptativa

Na abertura, símbolo do ícone acima de Photomark; flash breve e clique local de obturador, sem mudar a sessão de áudio. Se a resolução do perfil por GPS não chegar no primeiro segundo, exibe indicador sem texto e aguarda no máximo 3,5 segundos antes de mostrar a câmera. Sem áreas ativas ou sem permissão para localização, não prolonga a abertura. A proteção contra capturar com o perfil errado segue ativa.

### Photomark 0.1.98: ícone Original e abertura silenciosa

A abertura usa a arte inteira do ícone Original do seletor, sem cortar a câmera para mostrar só a seta. Em Ajustes > Ícone do aplicativo > Aparência da abertura, Claro e Escuro selecionam a arte e o fundo correspondentes sem alterar o ícone da Tela de Início. Photomark continua abaixo do símbolo; o flash é somente visual e o indicador e o limite de espera do GPS são mantidos.


### Photomark 0.1.99: espelhamento de selfies

Em Ajustes > Câmera, Espelhar câmera frontal controla somente a foto salva pela câmera frontal. A opção começa desligada e fica salva entre sessões. O espelhamento é aplicado à saída da foto, antes da aplicação do carimbo para manter seus textos legíveis; não muda o vídeo nem a prévia.

A tela de loading permanece branca nas duas opções de aparência da câmera desenhada. A animação visual pressiona o botão, fecha a íris e a reabre para revelar a seta; sem áudio. Com Reduzir Movimento, a seta aparece sem animação.

A câmera tem a galeria à esquerda e o botão de troca de lente à direita. Arraste a prévia da câmera para a direita. A galeria entra pela esquerda, também quando aberta pelo botão. Com uma foto aberta, deslize para a esquerda para avançar na ordem da faixa inferior e para a direita para voltar. Com zoom, o arraste move a foto.

Estilos Noite, Obra e Cinema usam a mesma receita no visor e na cópia capturada. O modo Noite não aciona exposição longa. A ordem é definida segurando um cartão em Estilos fotográficos e vale também no painel rápido. Na galeria, segurar seleciona e arrastar amplia o intervalo; segurar a mesma foto de novo abre o seletor de compartilhamento, inclusive para uma foto. Nada é enviado até confirmar no seletor do sistema.

Receitas Noite, Obra, Cinema e Retrato: curva monotônica de luminância independente de saturação e cor por faixa tonal; limitar a excursão cromática em conjunto preserva melhor o matiz. A curva/graduação é compilada uma vez por estilo em LUT 33³ e compartilhada entre visor e captura. Obra acrescenta nitidez de luminância leve. Referências conceituais: Adobe Lightroom (curvas e Color Grading), darktable color balance RGB / filmic RGB e RawTherapee (contraste local). Nenhum preset ou código externo incorporado.

Sem ordem manual, os seletores dão prioridade aos estilos de fotos efetivamente salvas no aparelho, por frequência e uso mais recente no desempate. Visualizar ou escolher um estilo sem tirar foto não altera a posição. A ordenação manual tem precedência e pode ser restaurada; a estatística fica só no aparelho.

A galeria de Capturas abre nas 90 mais recentes; no topo, continue rolando para ver as mais antigas em lotes de 90, sem mudar filtros explícitos nem perder a posição. No lado das mais recentes, forçar a rolagem para além do fim atualiza aparelho e catálogo e mostra o status de sincronização, sem criar envios novos. Busca mantém acesso ao conjunto filtrado todo. Exclusão em massa fica indisponível enquanto houver capturas fora da janela exibida.

### Photomark 0.1.103: controles da câmera

Ao alternar, a frontal começa em 1,5× e a traseira em 1×, inclusive na captura bloqueada. O zoom continua ajustável. A cápsula de perfil tem a borda inferior ancorada ao círculo, na mesma posição do perfil Pessoal, com quebra de linha para cima quando necessário.

Em Ajustes > Armazenamento, a lista mostra contas conectadas e o interruptor de upload automático por conta. O painel de detalhes não repete o controle. Desligar o upload não desconecta a conta nem altera capturas já feitas.

### Photomark 0.1.107: origem em vídeo e captura bloqueada

Vídeos pessoais e novas capturas bloqueadas com perfil local confirmado registram a origem local no índice. Contextos e registros antigos sem origem continuam desconhecidos; a câmera bloqueada mantém a proteção para perfis corporativos ou localização não resolvida.

A escolha automática por localização usa referências com origem local ou corporativa; regras legadas ambíguas continuam exigindo resolução. A prévia do editor usa o renderizador do carimbo com dados de exemplo, preservando os controles de edição.


#### Publicação e observações de validação da 0.1.107 (130)

A release privada usa o app compilado no commit `a71a06bc285427cd7fd45ec5b40cbbf97eb5646f`. O CI 48902615625 compilou para iPhone e aprovou 397 testes unitários; dois testes de interface falharam. No editor, a árvore acessível mostra os identificadores de Voltar e Salvar em contêineres com botões filhos, enquanto o teste procurava os identificadores diretamente em botões. A correção do teste de interface não foi concluída nem aplicada à release. Na câmera, o frame acessível produziu folga de 10,33 pt; medição da captura sintética mostrou aproximadamente 5,3 pt entre as bordas visíveis da cápsula e do aro. Não houve mudança de layout.

O IPA foi assinado no Signulous, conferido contra o código compilado e a assinatura anterior e publicado na release privada `native-ios-v0.1.107-build130`. SHA-256: `c489b451f8d45da1792b83905a73b2391f16b2c968bb9aaa39c1de45bc1d2d43`. O instalador executado localmente com a release remota retornou versão, build e hash esperados; o serviço em produção recusou acesso anônimo. A consulta autenticada do iPhone, a instalação e os fluxos no aparelho não foram verificados nesta entrega.


### Photomark 0.1.108: visualizador e carimbos removidos

Na foto aberta, o cabeçalho e os controles ficam sobrepostos à área de imagem, que preserva as proporções. O fundo da visualização em nuvem é preto; miniaturas e arquivos não são alterados. Imagens excepcionalmente altas continuam inteiras e podem ter espaço lateral.

A exclusão de um carimbo remove a definição do perfil local, não chama exclusão de fotos nem do índice. O filtro oferece separadamente etiquetas históricas de carimbos removidos já presentes na galeria, identificando origens não confirmadas. Isso não cria vínculo empresarial nem recupera arquivos que não entram no catálogo. A galeria pessoal consulta capturas locais, itens do Fotos vinculados ao índice e contas de arquivo pessoal; fotos de organização são consultadas separadamente pelo serviço empresarial. O vínculo do acervo antigo JMD Hamoa à organização exige identificação comprovada da conta e dos registros; não usar nome, GPS ou UUID isolado para atribuição e não ativar migração automática.


A 0.1.108 (131), commit de aplicativo `f8c29db`, foi compilada e inspecionada no CI 48915028142 sem simulador. Para gerar IPA sem simulador nesse workflow, usar `signing_candidate=true`, `device_only=false`, `skip_simulator=true`; `device_only=true` pula a preparação do IPA. O pacote assinado foi comparado ao código compilado e à assinatura anterior. O instalador executado localmente com a release privada retornou versão, build e hash esperados; o serviço de produção recusou acesso anônimo. O teste autenticado, gestos e aparência no iPhone não foram realizados. O vínculo de fotos históricas à organização segue pendente de comprovação no aparelho e não foi migrado.

## Photomark 0.1.109 (132) · 12/12/2026

Em Foto, o espelhamento frontal também mantém amarelo o aro de Opções. A bandeja aberta por si só não ativa o aro. Em Vídeo, a opção de espelhar foto não está presente. Na validação de controles agregados, conferir cada ajuste isolado, combinações e o retorno ao estado neutro após fechar a bandeja.

Código 9266ec4, CI 48929411172 para aparelho sem simulador. Verificadas 384 combinações de estados e transições da expressão Swift extraída. Signulous, assinatura CMS e código dos três executáveis conferidos com o candidato, perfis e direitos comparados ao build 131. Release privada native-ios-v0.1.109-build132, SHA-256 8f2f6cd00eeafc22d41f7b6f039f031c9bc175321679666920154d83ee21c3bc. O instalador local consultou a release remota e validou manifesto, retomada e hash. Produção recusou consulta anônima. Interface, consulta autenticada e instalação no iPhone não testadas. Esta entrega não inclui a recuperação empresarial.

## Photomark 0.1.110 (133) · 12/12/2026

A abertura escura usa LaunchArt/Titanium.png, sem indicador gravado. A aparência clara e a espera mínima de um segundo foram preservadas. Ao trocar arte de abertura, conferir os limites do assunto e da marca em retratos curtos e longos e comparar o SHA-256 do recurso no IPA antes e depois da assinatura. Nesta versão o PNG manteve b8690a0471123217e1d4d9f8d24f2f985bc12cf74bb737aca3fb2670b7b28418.

Código 8690f0c, CI 48931232614 para aparelho sem simulador. Geometria em nove tamanhos, código e CMS dos três executáveis verificados. Perfis e direitos iguais aos do build 132. Release privada native-ios-v0.1.110-build133, SHA-256 684c51d908c19e2b4034f99bc640aa712ee914440d412884e613fb7d827333be. O instalador local verificou o manifesto e baixou o pacote remoto em partes com hash idêntico. O serviço em produção recusou acesso anônimo. A instalação, a consulta autenticada no iPhone e a aparência no aparelho não foram testadas. Sem alterações na recuperação empresarial.

## Acervo privado anterior · diagnóstico anterior ao build 134

Fotos da organização consulta registros de capturas do serviço. Arquivos migrados diretamente para o Drive não geram esses registros. Com drive.file, conseguir ler a pasta e validar seu proprietário não prova acesso aos filhos. Na investigação, o seletor oficial do Google enumerou os arquivos da pasta verificada, enquanto a credencial do app retornou zero JPEGs na consulta original, antes de filtros locais. Isso não comprova remoção no aparelho.

O caminho separado Meu acervo anterior exige que conta, organização, pasta, proprietário e perfil correspondam ao vínculo revisado. A lista e a abertura consultam o Drive sem criar capturas. O módulo público de inventário não habilita nenhum vínculo. Manter o inventário aprovado fora do Git e do CI. Ao validar uma nova autorização do Google Picker, comparar a contagem bruta com IDs únicos de arquivo e captura, testar miniatura e JPEG integral com tamanho e SHA-256 e negar acesso após troca de titular ou de pasta. Não substituir esse teste por uma listagem obtida com outra credencial. Só liberar após conferir a leitura real. A reversão desabilita o vínculo privado e não exige excluir ou mover fotos.

## Photomark 0.1.111 (134) · 12/12/2026

Organização e equipe → organização do titular → Meu acervo anterior usa uma consulta privada. Distinguir linhas carregadas, arquivos selecionados e acesso efetivo. Nesta recuperação funcionou selecionar até 50 IDs pendentes por vez e conferir o conjunto de IDs via credencial empresarial após cada confirmação. O retorno de uma seleção maior não garantiu acesso. Essa observação não estabelece um limite oficial do Google.

Na publicação do serviço, preservar o inventário revisado na montagem privada, substituindo business-owner-snapshot.mjs antes de empacotar. A montagem padrão com o módulo vazio oculta a opção por segurança. Manter inventário, fotos e credenciais fora do Git e dos artefatos de CI.

O leitor isolado com a credencial empresarial confirmou o inventário completo, tamanho e SHA-256 de dois JPEGs integrais e uma miniatura em requisições separadas. A tentativa agregada falhou na leitura. Passaram 189 testes do serviço e produção rejeitou consultas anônimas. Código f3d5a59, CI 48962198111 para aparelho sem simulador. Conferidos código e CMS dos três executáveis, perfis e direitos frente ao build 133, manifesto e hash no instalador local com release remota. Release native-ios-v0.1.111-build134, SHA-256 991e77ce01c570905187c55a3dc2fe35c02dda02411b44f2e253b43bfa5a8d06. Sem teste autenticado na interface do iPhone ou instalação física.

## Photomark 0.1.112 (135) · 12/12/2026

Fotos da organização e a galeria do próprio titular agora incluem as fotos privadas com cadeado. A entrada Meu acervo anterior do build 134 foi retirada. O catálogo de equipe permite que administradores vejam as capturas verificadas da equipe. Por isso a união ocorre na leitura, sem inserir registros privados nesse catálogo. A chave reúne organização, autor e ID de captura normalizado. O vínculo durável do serviço continua a validar a origem e o titular. Não incluir originais privados no cache da equipe, em uploads ou no RDO. Para reverter a apresentação, restaurar as telas do build 134 em nova versão, preservando o vínculo e o Drive.

Duas consultas reais pelo leitor isolado com a credencial empresarial reproduziram o inventário aprovado. Conferidos dois JPEGs integrais por tamanho e SHA-256 e uma miniatura. A lógica Swift compilada separadamente reproduziu a lista com os mesmos IDs e a mesma ordem ao recriar o escopo e ao filtrar pelo titular. Casos sintéticos cobriram colisão de identidade, troca de conta e negação por organização e papel. Passaram 19 testes direcionados do serviço. Quatro rotas em produção recusaram acesso anônimo.

Código e45f3d8, CI 48966036787 para iPhone sem simulador. Conferidos código, assinaturas CMS, perfis e direitos do app e das duas extensões. Release privada native-ios-v0.1.112-build135, SHA-256 0d858a2a2bfc7140e42c083b11b376c0a5d92d9cd7bc31c7fc0a13b99e8928dc. O instalador local leu a release publicada e confirmou manifesto e hash integral. O instalador de produção bloqueou a consulta anônima. Sem teste autenticado do atualizador ou da interface deste build no iPhone.

## Photomark 0.1.113 (136) · 12/12/2026

A prévia usa as coordenadas do QR no buffer do Vision, a rotação relativa, o espelhamento e o recorte central do visor. Os cantos não interceptam gestos. A cápsula com o domínio e o X tem duas ações independentes. Conferir o conteúdo atual ao tocar, entregar ao sistema somente URLs HTTP(S) explícitas válidas e completas, sem completar www ou cortar o conteúdo. Outros resultados continuam selecionáveis como texto. O X suprime o mesmo QR até sair do quadro. Para conferir a geometria, usar códigos sintéticos em várias posições e proporções. Nunca abrir links da imagem de referência.

Para gerar um IPA no fluxo native-ios.yml sem simulador, usar signing_candidate=true, skip_simulator=true e device_only=false. O parâmetro device_only=true pula inclusive a etapa que monta o IPA. O run 48972867127 compilou e não encontrou o arquivo para envio. O run 48973658930 usou o mesmo código 310c1ea com os parâmetros de empacotamento.

Três casos XCTest executados em Swift no Windows cobriram validação de URL, dispensa, troca, reaparecimento, rotação, espelhamento, recorte e posição. Em 24 quadros com QR sintético decodificados pelo OpenCV e processados pela lógica Swift, seis destinos ficaram íntegros e 18 conteúdos permaneceram sem abertura web. A comparação visual foi feita com uma representação geométrica sintética. Vision ao vivo, gesto de toque, abertura pelo sistema e aparência final no iPhone ainda não verificados.

Release privada native-ios-v0.1.113-build136, SHA-256 1df1fb8e5bc20d26cf8373af999065fda8ed61f7945a6378f793f221e0b51129. Conferidos código e assinaturas CMS do aplicativo e das extensões, perfis e direitos frente ao build 135. O instalador local com a release real confirmou o manifesto e o hash do IPA completo. O instalador em produção recusou a consulta anônima. Sem instalação autenticada no iPhone.

## Photomark 0.1.114 (137) · 12/12/2026

Os builds 135 e 136 consultavam o acervo privado em Fotos da organização. A grade Capturas usava apenas arquivos locais, identificadores já vinculados no Fotos e catálogos de contas pessoais. Todos os perfis conta toda a projeção após os filtros. O percentual do iPhone mede armazenamento ocupado. Uma etiqueta histórica sem escopo gerava uma segunda opção. Na ausência de conflito com perfil local, o filtro anterior também aceitava origem incerta com UUID coincidente.

Capturas agora consulta o leitor empresarial com a sessão verificada do titular para os perfis ativos autorizados. Verificar Todos os perfis e o perfil empresarial com o símbolo building.2.fill, depois Padrão, outra empresa, troca de titular, filtro Local e conta pessoal. A origem incerta continua na visão geral privada. Aplicar o filtro empresarial antes de agrupar cópias. O arquivo privado do Google é identificado pelo ID do arquivo e a captura por organização, titular e ID. A grade apresenta blocos de 90 e mantém o total filtrado. As linhas privadas só abrem pelo leitor protegido, sem formar itens exportáveis, cache compartilhado, filas ou RDO.

A consulta isolada, apenas de metadados, confirmou o inventário revisado completo pela conexão empresarial. O catálogo compartilhado permaneceu vazio. Quatro rotas em produção rejeitaram acesso anônimo. Passaram 11 testes do serviço e três XCTest em Swift no Windows com tipos de plataforma substituídos. O cenário sintético de 55 registros comuns disjuntos e 783 privados resultou em 838 e 783, respectivamente na visão geral e na empresarial. Conferir no aparelho o usuário efetivo, instalação, totais reais, rolagem, abertura e fechamento. Não inferir a contagem de um perfil pela visão geral.

Código 824624c, CI 48984690461 sem simulador. Publicação privada native-ios-v0.1.114-build137, SHA-256 f693d80ff20822d4b024f199b3fc3665a76e4d8fe8ca5a7a9eb8ce160762e6c5. Conferidos os três executáveis, assinaturas CMS, perfis e direitos frente ao build 136, manifesto e hash pelo instalador local com a release remota. Produção recusou consulta anônima ao instalador. Para evitar prévia web, envio Git somente por tags com implantação automática desativada na revisão. Nenhuma alteração do serviço em produção. A reversão da apresentação não requer mudança de dados.

## Photomark 0.1.115 (138) · 12/12/2026

Na reprodução das 11h59 às 12h02 BRT, o total observado no aparelho passou a 838 e o titular relatou que as fotos voltaram a sumir. A coleta temporária do serviço registrou duas listas privadas 200, uma cancelada e uma consulta de perfis 503. Para miniaturas, houve 26 respostas 200, 56 respostas 503 e 64 cancelamentos. Para imagens houve três 200, três 503 e um cancelamento. São requisições agregadas, sem atribuição a pessoa ou arquivo. A coleta foi encerrada. O código exato das 11h48 e a dependência interna responsável por cada 503 não foram capturados.

O build 137 apagava a lista antes de validar o próximo resultado e repetia a leitura empresarial quando o catálogo pessoal mudava. Uma falha em perfis ou na lista deixava só as demais linhas na grade. O build 138 mantém a última projeção válida no mesmo escopo diante de falhas transitórias de serviço. Valida a geração da resposta e a identidade. Ao mudar de titular, perder autorização ou sair do escopo, descarta a projeção privada. Uma recusa explícita invalida a visualização. O símbolo de armazenamento continua presente. A remoção do cadeado visual e da faixa de capacidade em Capturas não muda acesso, entrega, RDO nem contas.

Em testes de regressão, repetir a passagem de 55 para 838 com 783 registros sintéticos únicos, mudar o filtro para Padrão, sair da sessão, simular resposta antiga, reconectar e negar o acesso. Conferir em separado a disponibilidade das miniaturas. A grade não deve recorrer ao arquivo completo, mesmo sem miniatura no provedor. Ordenar tela, vizinhança e lotes ociosos com a cena ativa. A fila privada limita três chamadas simultâneas e 12 inícios de miniatura por dez segundos. As aberturas têm preferência. Cache de originais em Caches com proteção completa, limite de 64 arquivos ou 256 MiB, reserva de 512 MiB, descarte por uso e limpeza nos ajustes. Pode ser removido pelo sistema. Revalidar conta, perfil, arquivo, autorização e versão antes de reutilizar. Para o acervo do titular a validação exige o manifesto atualizado e a conferência de tamanho e SHA-256.

A consulta isolada em leitura, com identidade de referência e conexão empresarial real, confirmou 783 arquivos e 783 capturas no manifesto. Nenhuma imagem real no CI. Quatro testes de escopo e três testes de fila, disco e resolução passaram com Swift no Windows, adaptando dependências da plataforma e SHA-256 via BCrypt. Em 838 miniaturas sintéticas foram transferidos 1.716.224 bytes e nenhum original. Três aberturas, incluindo nova instância do cache, transferiram um original de 262.144 bytes. O ensaio cronometrado atingiu 72 miniaturas em janela de 60 segundos. O cliente com transporte sintético recuperou 503, recusou 403 com cache preenchido e bloqueou a troca de titular. Serviço empresarial com 189 testes aprovados e 14 ignorados.

A câmera principal usava prioridade equilibrada e a extensão usava velocidade. Ambas passaram a usar qualidade e o maior par de dimensões compatível com o formato ativo e o teto da saída. Preservados o preset de foto, a lente e o fator frontal de 1,5× quando disponível. A resolução solicitada não garante a entrega. Conferir PhotoResolution no aparelho, comparando dimensões resolvidas, pixels, orientação e EXIF do original e do JPEG. Os bytes do callback são preservados no original local. A composição mantém a escala de um pixel e recorta pela proporção selecionada. O plano de armazenamento continua definindo quais variantes são enviadas. Em 24 combinações sintéticas a geometria de 4:3 manteve o raster inteiro. O teste UIKit de JPEG e EXIF ficou para ambiente Apple. Sem teste físico da nova versão ou uso de simulador.

Código cb06ff40463794b3cd68073a4b09e924fb925086, CI 48989749894 para iPhone, sem simulador. [Release privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.115-build138) como versão mais recente. SHA-256 152a0faebba25c79fc5f2b4bd6b486b2218bad5923bdc41544424590dbda249e, 71651982 bytes. Conferidos os três executáveis e assinaturas CMS, perfis e direitos iguais aos do 137. Instalador local com release publicada confirmou manifesto, versão, build e hash completo. O serviço em produção recusou acesso anônimo com HTTP 404. Instalação autenticada no aparelho pendente de confirmação.

## Photomark 0.1.116 (139) · 12/12/2026

O visualizador conservava uma URL local mesmo depois de a entrega verificada liberar o arquivo. A prévia podia continuar disponível enquanto a leitura seguinte falhava. A reprodução foi sintética. A telemetria agregada das 12h28 às 12h33 de Brasília não identifica a captura, o build instalado ou o status HTTP da tentativa das 12h30. Não há comprovação de perda.

A abertura local é coordenada com a limpeza. Quando o caminho desaparece, a alternativa exige recibo de entrega verificado, conta conectada, variante, nome, identificador e SHA-256 correspondentes. Uma revisão antiga do catálogo não impede consultar a revisão atual autorizada. Somente falhas transitórias admitem uma nova tentativa automática. A prévia nunca fornece as dimensões nem os dados técnicos do painel ⓘ. O painel usa os bytes completos e oculta campos ausentes. Não há integração de Siri ou Busca Visual. O preenchimento inicial só afeta a exibição. Dois toques ou pinça permitem ajustar o enquadramento. O calendário Data permite limpar o filtro.

Cinco testes Swift em Windows cobriram leitura, reabertura, negação, falha transitória, metadados, calendário, deslocamento, preenchimento, ajuste e limites de pan. Adaptadores locais substituíram dependências de iOS e criptografia por SHA-256 do Windows. Código 1a30ce00a7bb622daf2b13c83ff3e09ec82f771b, CI 48993732891, compilação para iPhone sem simulador. [Release privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.116-build139) publicada com 71762390 bytes, SHA-256 73753da4b9506fb96c27625b29bf135c0201b8d1aae36cff720b3bee16b8fb17. App e extensões com assinatura CMS verificada e mesmos direitos e perfis do 138. O instalador local validou manifesto e arquivo publicado. O instalador de produção recusou acesso anônimo com 404. A comprovação dos gestos, do painel e da abertura no aparelho fica pendente.

## Capturas e armazenamento explícito em lote · 0.1.117 (140)

Em Capturas, Selecionar → ⋯ → Selecionar todas considera a projeção filtrada inteira, inclusive além da janela inicial da grade. Ações de exportação, migração pessoal e lixeira continuam indisponíveis em seleções que incluam o acervo privado. O proprietário pode conferir esses itens no destino privado já autorizado. O direito de leitura histórica exige revalidação online e não concede uma licença de uso offline. Os itens sem direito, pendentes no início do lote, sem origem comprovada, em vídeo ou fora dos formatos aceitos são ignorados. Desmarque os itens protegidos para compartilhar os demais.

| Ação ou destino | Suporte efetivo | Limite |
|---|---|---|
| Disponível offline | Guarda os bytes integrais da variante escolhida em Application Support com proteção completa, fora do backup e do cache temporário. Usa conta, perfil pessoal explícito, origem e versão. | Não cria um álbum no Fotos. A origem deve continuar identificável na galeria. Não concede acesso empresarial sem rede. |
| Google Drive pessoal | Conexão do próprio arquivo do app, pasta privada com direito de inclusão, recibo de ID gerado antes do envio e conferência por tamanho e SHA-256. | Uma pasta compartilhada ou ambígua impede a ação. Uma nova conexão ou mudança de revisão exige nova validação. |
| OneDrive pessoal | Pasta privada do app, sem sobrescrita, conferência dos bytes e do identificador de versão para a cópia existente. | A conta precisa da permissão Files.ReadWrite.AppFolder validada na conexão. |
| Google Drive empresarial | O servidor exige permissão de gestão, papel de proprietário, vínculo revisto de conta, organização e perfil, pasta privada, permissão de gravação e ACL exclusiva do proprietário. A confirmação identifica quem terá acesso. Só aceita JPEG pessoal até 20 MB. | A ação não usa o catálogo de equipe. Reserva de ID em privateCopyReceipts, sem alteração de permissões, RDO ou catálogo histórico. Arquivos enviados ficam na pasta do Drive. A conferência de históricos usa a lista privada existente, sem upload. |
| Outros destinos empresariais | Ocultos quando não há uma rota autorizada com a mesma garantia de isolamento. | A permissão de captura compartilhada ou o papel administrativo sozinho não substitui o vínculo privado. |

Somente na nuvem oferece liberação opcional da cópia criada por Disponível offline, depois de conferir autorização e integridade por item. Conserva Processed, Originals, Fotos, outras nuvens, filas e as versões originais. Um erro ou divergência conserva a cópia gerenciada. A tela permite cancelar e retomar pendências do lote aberto. Ao sair da tela, uma nova seleção reconcilia o conteúdo pelos recibos. Não existe tarefa permanente em segundo plano.

**Verificação de publicação do serviço.** O arquivo business-owner-snapshot.mjs do Git nega acesso por padrão. Conferir o pacote que está atendendo o app e montar o candidato fora do Git com o mesmo vínculo privado e o conjunto exato de 783 assinaturas. Interromper se o conjunto, o vínculo, as credenciais existentes, limites ou o estado de observabilidade divergirem. Nunca anexar o módulo privado ao pacote do iPhone, testes ou documentação. A versão Cloudflare 2d889c9c-dbee-4d12-b09c-c02e95199dfe corresponde ao pacote conferido, com 100% do tráfego e HTTP 401 nas consultas anônimas de capacidade, arquivo histórico e catálogo empresarial. A versão anterior para reversão é 61ac5cc1-d0ca-4460-9b39-b9c3318648e3.

Passaram 192 testes Node do serviço sem emulador e dois testes Swift do armazenamento em disco no Windows. Com adaptadores sintéticos de provedor, o fluxo Swift executou duas passagens de 838 itens, com uma leitura de manifesto por passagem, 783 conferências históricas e 55 envios simulados na primeira passagem, nenhum envio adicional na segunda. Negou seleção sem confirmação, troca de titular e papel sem permissão. Os testes dos provedores pessoais mantiveram a data incorporada ao nome, recusaram conflitos e evitaram duplicação. A primeira tentativa no Xcode exigiu o argumento knownCaptureDate. O nome da seleção já contém a data, então o argumento de contingência é nil. Nenhum desses testes fez transferência real.

Código 96a19b737440c6d06722e76d11e0ce949536c24d, [CI para iPhone](https://github.com/Sagittaryuz/photomark/actions/runs/48996224686) e [release privada 0.1.117 (140)](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.117-build140). SHA-256 17d68ba7555e89e96bd743e062a2464103335cb84abe2d9fffe3ce7eb1f5c340, 71901146 bytes. App e duas extensões com código e assinaturas CMS conferidos contra o candidato. Perfis e direitos iguais aos do 139. A release estável foi conferida como mais recente e o instalador local validou manifesto e hash contra a distribuição publicada. O serviço em produção recusou acesso anônimo com 404. Sem simulador ou teste físico. Faltam conferência visual, interação tátil, teste de persistência após reiniciar o iPhone e uso autenticado dos destinos em aparelho. Transferências de fotos de usuário não foram executadas.

## Câmera e ativação por localização · 0.1.118 (141)

Opções fica à esquerda e o perfil à direita. Os espaços da fileira mantêm a posição do obturador. A cápsula acompanha o perfil, respeitando a margem lateral. O cadeado continua à direita durante a gravação rápida. Ao conferir a fileira, testar também o toque e a pressão longa no perfil e o gesto de bloqueio.

Em 140, o mapa e o salvamento consultavam todas as áreas válidas nas preferências locais, inclusive desativadas ou de perfis removidos. A remoção de um perfil não apaga essas áreas. Reproduzimos as duas falsas colisões com dados sintéticos. O editor empresarial já usa o UUID da organização e a lista de perfis do armazenamento real, com o rascunho substituindo somente a própria referência. A sincronização limita os perfis corporativos a organizações disponíveis e restringe o cache à identidade verificada.

O mapa e o salvamento agora conferem as mesmas referências disponíveis por UUID e origem. Regras ausentes são preservadas. Um perfil disponível com outra origem continua distinto, mesmo com UUID igual. A câmera não desempata automaticamente entre perfis concorrentes que voltam a estar disponíveis. Se só houver uma área próxima indisponível, a câmera continua aguardando. Regras legadas ambíguas continuam exigindo confirmação. Nenhuma migração de perfis ou fotos.

[CI para iPhone](https://github.com/Sagittaryuz/photomark/actions/runs/49346443127) com 13 testes de localização aprovados em macOS com CoreLocation e compilação de aparelho. Geometria calculada em oito larguras de 320 a 440 pt. Sem simulador ou teste físico. A causa específica no aparelho depende das referências de áreas presentes naquela instalação.

Código 87c9789d6da9e3b50aa12e1dd401f2a1987f3236, [release privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.118-build141), 71915042 bytes, SHA-256 7fbb84d6bda24f4349cca808b848b2bcd4e31d7556c89ab7a32752c76d7ff28d. Código e assinaturas CMS do app e duas extensões verificados. Mesmos perfis e direitos do build 140. Release mais recente conferida, manifesto, intervalo e hash validados no instalador local com a release publicada. Instalador em produção recusou acesso anônimo com 404.

## Visualizador, diagnóstico e câmera bloqueada · 0.1.121 (144)

Em Capturas, o visualizador abre a foto inteira na proporção original. A faixa e os controles ocupam a região abaixo da foto. Deslizar para cima ou tocar em ⓘ mostra os dados do original. O mapa usa as coordenadas presentes nos metadados. O gesto de subir ignora deslizamentos predominantemente horizontais e fotos ampliadas.

O perfil da câmera indica quando aguarda localização e quando foi determinado automaticamente. O estado de um arquivo decorre da rota de leitura bem-sucedida. O aviso de sincronização pendente consulta o registro da captura para os destinos conectados. Quando a limpeza local já ocorreu, a leitura usa o identificador do registro de transferência verificado. O diagnóstico fica em Configurações → Sobre.

No mapa de localização, Enquadrar áreas em conflito conserva o centro da área em edição. Na extensão de captura bloqueada, o seletor de perfil pede ao iOS a abertura da câmera completa. A galeria também usa a passagem autenticada existente. Operações em lote mostram os itens que precisam de atenção e retomam sem repetir os já concluídos.

[CI para iPhone](https://github.com/Sagittaryuz/photomark/actions/runs/49413350712) aprovado. Com dados sintéticos, foram exercitados os gestos de câmera e informações, o enquadramento, o zoom, a origem dos bytes e a seleção do destino autorizado. A confirmação visual e a autenticação no iPhone físico estão pendentes. Siri e busca por imagem ficam fora deste pacote.

Código 421c6622a7717de20b8e28339b239a4c2322cff9. [Release privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.121-build144), 71962030 bytes, SHA-256 90cd1ba7b2f02d45b66890d25923e3cab1c0db3d81bcbb42f50b6b5249ebd673. Assinaturas do app e extensões conferidas. O instalador local leu a publicação e conferiu o manifesto e o IPA. A conexão com o instalador em produção foi reiniciada durante as tentativas deste ambiente.

## Foto selecionada, Siri e Google Lens · 0.1.122 (145)

O painel de informações oferece as ações externas apenas para fotos com origem pessoal comprovada. Pedir à Siri disponibiliza ao sistema uma cópia JPEG sem metadados por até dois minutos, após confirmação. A pessoa aciona a Siri no iPhone. O contexto é revogado ao fechar a tela ou passar o app para segundo plano. A integração exige iOS 26 e Apple Intelligence disponível.

Google Lens usa a seleção de arquivo oferecida pelo Google. O Photomark prepara uma cópia JPEG sem metadados, permite salvá-la em Arquivos e abre o Google Imagens. A pessoa seleciona a cópia no Lens. O reconhecimento de fotos no iPhone depende do funcionamento dessas interfaces no aparelho.

O teste com dados sintéticos confirmou substituição, revogação e expiração da concessão da Siri. Em navegador de computador, o Lens recebeu o JPEG sintético e mostrou resultados. [CI para iPhone](https://github.com/Sagittaryuz/photomark/actions/runs/49416559558) aprovado na segunda tentativa, depois que a primeira foi encerrada sem máquina macOS. Sem verificação no iPhone físico.

Código fa51d12ba1aed9a4b0324388c07baf068b722626. [Release privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.122-build145), 72013701 bytes, SHA-256 b4da41f4020df5bfb4051d2ef98f6b2f289fd9ef550387b43edcf51d1b7305f5. Assinaturas CMS e direitos de app e extensões conferidos. Manifesto e IPA validados no instalador local com a release publicada. A consulta anônima em produção retornou HTTP 404 por HTTPS.

## Google Lens por colagem e medições de fotos · 0.1.123 (146)

O painel de informações mostra apenas Google Lens como ação de busca externa. Em fotos pessoais elegíveis, o botão copia um JPEG sem metadados para a área de transferência local por três minutos e abre o Google Imagens. A pessoa autoriza a colagem no iPhone. A entidade, a atividade e a sessão de Siri foram removidas.

O obturador é liberado depois da gravação atômica do original. A prévia processada pode aparecer assim que a cópia processada é gravada, antes do preparo de envio. Os registros PhotoPerformance trazem tempos de câmera, captura, gravação e dimensões. GalleryPerformance informa tempo de abertura, hits de armazenamento e bytes do original baixados. Nenhum desses registros inclui fotos, URLs, contas ou coordenadas.

A câmera já solicitava a maior dimensão oferecida pelo formato ativo e a maior prioridade de qualidade suportada. A auditoria preservou lente, zoom, modo, proporção escolhida e o tratamento de metadados. A validação sintética cobre seleção de dimensão nativa. Comparações de resolução efetiva, baixa luz, movimento, tempo e colagem dependem do iPhone físico.

Código 5400edd44c8ead7f243cb2d7889e425ffb331081. [CI para iPhone](https://github.com/Sagittaryuz/photomark/actions/runs/49422359298) aprovado. [Release privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.123-build146), 71970741 bytes, SHA-256 92c60e8985ad5edc512f34d961745c0c8d61504810b60b85437ac2ff26027983. App e duas extensões tiveram assinaturas e direitos conferidos. O instalador local verificou o manifesto e o pacote publicado, e a consulta anônima em produção retornou HTTP 404.

### Abertura por localização e indicadores das miniaturas

A abertura anterior liberava a câmera em Pessoal após um prazo fixo. O observador do GPS também podia ler a propriedade antes de ela receber a posição recém-publicada. A câmera completa usa a posição recebida pelo observador, mantém a abertura por pelo menos um segundo e aguarda até oito segundos por uma decisão quando há áreas válidas. A posição certa dentro da área seleciona o perfil com sua origem. Fora das áreas, a abertura usa Pessoal. Sem uma decisão segura, o aviso mantém a câmera bloqueada até o OK. Depois da confirmação, a localização fica suspensa para a seleção daquela sessão. A troca manual continua disponível. Uma nova abertura ou retorno do segundo plano reinicia a resolução. Os contextos de captura e o perfil pré-selecionado do compartilhador aguardam essa decisão.

Nas miniaturas, a cópia interna usa a seta circular já usada para armazenamento offline. A cópia na biblioteca Fotos usa a flor. As duas cópias podem aparecer juntas. Os destinos e o progresso de nuvem mantêm a mesma identificação.

A conexão organizacional e a sessão de upload são etapas diferentes. Um registro reservado com destino verificado comprova a reserva. Uma falha ao criar a sessão remota ou ao gravar essa sessão pode deixar o mesmo estado reservado. Para corrigir o início do envio, é necessário confirmar o retorno específico com o titular autenticado e verificar a captura na pasta privada esperada. Preserve a reserva, a identidade do armazenamento e o original para retomar sem duplicação.

Artefato iPhone 0.1.124 (150), código 1b3d30db28be834dfe6f5bc4d5b3ea64389a41f2. O workflow 49545296429 passou nos 19 testes e compilou o pacote para iPhone sem simulador. Assinatura CMS e código do app e das duas extensões conferidos com a candidata. O instalador local leu a publicação privada e verificou manifesto, intervalos e SHA-256 d632d44aee1ef5fdd568845161e51d9df00cc7218b1d1457d5bb866cac7abe3f. O endpoint de produção recusou acesso anônimo. O gesto pelo Botão de Ação, a confirmação do aviso e a aparência dos ícones aguardam validação em iPhone físico.

### Vínculo do acervo histórico após substituir o carimbo empresarial

O identificador da apresentação do carimbo pode mudar ao publicar outro layout na mesma organização. O acervo revisado mantém a identidade histórica da captura no manifesto privado. A leitura usa essa identidade no vínculo completo aprovado e ainda exige o perfil vigente da organização, o titular autenticado, a mesma conta, a pasta privada e o manifesto exato de arquivos. Nenhuma identidade de captura é regravada. A capacidade de escrita usa a validação anterior.

O total da galeria é contado antes da janela de 90 miniaturas. Itens apenas reservados para upload ficam fora do catálogo de envios verificados. Ao investigar divergência, confira separadamente a paginação do Drive, a existência do perfil vigente, o vínculo histórico e o filtro efetivo do aparelho. A visibilidade da pasta por uma conta no navegador não comprova o acesso pela sessão empresarial do app.

Correção publicada no Worker empresarial em 15/12/2026 a partir de 1d412fdce6df0d5b764f0bbb2996e791e51e7eb3. Versão Cloudflare ce22fe8c-8513-4db8-8b39-4e46022e45a0 com 100% do tráfego. A versão anterior para reversão é 2d889c9c-dbee-4d12-b09c-c02e95199dfe. Os bindings permaneceram iguais. Conferidos 783 JPEGs em oito páginas por metadados do Drive, com correspondência integral com o manifesto. A leitura, miniatura e abertura foram testadas com dados sintéticos após substituir o UUID do carimbo. Seis rotas de produção recusaram acesso anônimo. A contagem pela sessão autenticada do iPhone ainda exige validação no aparelho. A versão assinada continua 0.1.124 (150).

### Photomark 0.1.125 (151) · acervo, retomada e sincronização

O Mapa descartava o acervo porque a autorização de leitura só era considerada em Capturas. Ambos usam a mesma seleção privada e revalidam o titular, a organização, a pasta e o perfil. O mapa usa coordenadas válidas do Drive ou do EXIF do original aberto. Sem coordenadas, a captura permanece na lista. Miniaturas, coordenadas e originais ficam separados em Application Support, protegidos e excluídos do backup. Limites de 256 MiB, 4 MiB e 4 GB, respectivamente, com até 2.048 entradas por grupo e reserva de espaço. A reabertura do original exige autorização vigente e integridade dos bytes.

Retomar a sessão pelo seletor preserva a navegação. A solicitação explícita de câmera reinicia o modo Foto. O iOS decide as janelas de processamento. A fila usa os registros existentes após interrupções. O serviço rejeitava sessões de upload do Google com parâmetros adicionais de transporte. A correção 1b8834d valida a sessão canônica por consulta de posição antes de gravá-la, sem repetir a criação.

O serviço 4338928 passou a concluir a verificação após o último bloco e a retomar recibos interrompidos pela reserva existente. Em 15/12/2026, o servidor registrou 37 recibos para as 37 capturas acompanhadas. Os 37 objetos corresponderam por ID, tamanho e SHA-256. As nove páginas do Drive devolveram 820 JPEGs únicos e privados, incluindo os 783 históricos com os mesmos IDs, nomes e tamanhos. A contagem da pasta não determina o total de uma tela filtrada no iPhone. A versão do app instalado e a apresentação física continuam sem confirmação.

Validação sintética com 838 itens, três transferências simultâneas no máximo, zero originais na grade e uma transferência integral em três aberturas. No serviço, 232 testes passaram, além de 15 com emulador Firestore. O [CI para aparelho](https://github.com/Sagittaryuz/photomark/actions/runs/49595718412) aprovou 19 testes e a compilação. Código 187f3b64a619caa62710de71bb40db96a201571d, pacote 962807e46b376a5f4c765008cfaa7b23c35d738b com alteração restrita ao workflow. [Versão privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.125-build151) de 72.037.961 bytes, SHA-256 13feb12fdd51aa1c0b5b6e8e39de30e553fbf9ec095e7abe59db152f5799e381. Conferidos código e assinatura CMS dos três binários, perfis e direitos do build anterior, manifesto e bytes da versão publicada no instalador local. Produção recusou acesso anônimo com HTTP 404. Sem teste físico ou simulador nesta entrega.

### Photomark 0.1.126 (152) · câmera, gestos e acessibilidade

A [revisão de interação](REVISAO-INTERACAO-152.md) explica os cenários reproduzidos, a comparação com o build 151 e as verificações físicas pendentes. O arraste da grade acompanha o dedo. Os gestos de abrir informações, fechar e paginar preservam os limites do zoom. A pinça amplia no ponto de contato. A faixa de miniaturas passou a usar um índice de posições. As preferências de acessibilidade são respeitadas nos controles compartilhados. A integração de armazenamento, a resolução de captura e as permissões foram preservadas.

Código `445600454ad4d11a52bd6574d3facc957d315e51`. A revisão de empacotamento `7916b9c89abcd0e8e16eac5398faa701f0b6f276` reutilizou o workflow do build 151. A primeira execução dessa revisão excedeu o limite de 20 minutos. A [segunda execução](https://github.com/Sagittaryuz/photomark/actions/runs/49710684787/attempts/2) concluiu os 25 testes e a compilação Release para aparelho com Xcode 26.3. Nenhuma proteção de CI foi removida. Para manter o repositório limpo no Windows, rode a verificação de CMS em uma pasta temporária. O OpenSSL distribuído com o Git pode gravar um arquivo literal ao receber `-out NUL`.

[Publicação privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.126-build152) em 16/12/2026 às 01h13 de Brasília. IPA de 72.069.264 bytes com SHA-256 `1090f2771c98d3487cbd620d04bc0c3577609f9855bcfa4cd3d742fbca64e7b8`. Conferidos os três executáveis, assinaturas CMS, perfis de assinatura e direitos frente ao 151, recursos visuais e parâmetros de integração. O instalador local consultou a release privada, conferiu a versão, o manifesto, o tamanho por HEAD e as nove partes do arquivo com hash integral. O instalador publicado estava sem versão fixada e respondeu HTTP 404 ao acesso anônimo. Sem simulador, consulta autenticada do iPhone ou teste físico nesta entrega.

### Photomark 0.1.127 (153) · confirmação do Google Drive da organização

Na versão anterior, a conclusão da preparação da pasta e a seleção do provedor usavam o mesmo aviso em caso de erro. A seleção voltava a gravar o Google Drive mesmo quando o destino já estava correto. Com uma leitura da galeria em curso no emulador Firestore, a gravação foi abortada por contenção e o app recebeu HTTP 503. Essa reprodução confirma o defeito. O alerta antigo, sozinho, não permite atribuir uma ocorrência específica a essa etapa.

O serviço valida o vínculo do titular antes de reconhecer uma seleção já ativa. Na reprodução, retornou HTTP 200, sem gravação na organização. A seleção repetida passou de cinco para três chamadas ao banco no caso sem contenção. O fluxo de troca efetiva de destino mantém a gravação. A [versão do Worker e a reversão](../PROJECT.md#verificação-do-google-drive-da-organização-em-16122026) estão registradas no projeto.

Em Organização e equipe → organização → Armazenamento em nuvem → Google Drive, abrir e verificar novamente apenas consultam o estado. O serviço confere a conta e a pasta privada. O app distingue uma conta vinculada, uma pasta disponível para seleção e um destino ativo. A confirmação de configuração é explícita. Se a resposta da seleção se perder, o app consulta o estado uma vez sem repetir a escrita. Uma troca de titular ou o fechamento da tela invalida a operação em curso.

Passaram 245 testes do serviço e 17 com o emulador. Um ensaio local adicional ligou o fluxo Swift ao Worker e ao emulador, com credenciais e Google sintéticos. Foram conferidos reentrada, reconexão, pasta sem escrita, indisponibilidade, recuperação e recusa de outro titular. A compilação temporária no Windows isolou funções de imagem e hash que dependem de CryptoKit. O [CI para aparelho](https://github.com/Sagittaryuz/photomark/actions/runs/49768720158) testou o cliente completo no macOS, com 54 testes Swift aprovados, e compilou o app em Release. Código `14814b66d1b82f9c7c69bf3c16c4f3530ff520b1`, revisão de empacotamento `7e66d566253e711d03aba7f8f027f960a43ea23e` com diferença restrita ao workflow já usado no 152.

[Versão privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.127-build153) de 16/12/2026 às 07h11 de Brasília. IPA de 72.105.052 bytes e SHA-256 `7fb5637f4acae908f85d7036a066f8f169c7e42e40c9a28b501e5bf8674b9cce`. O código e as assinaturas CMS dos três binários foram conferidos. Os perfis de assinatura, os direitos e os parâmetros de integração coincidiram com os do 152. Passaram os nove testes do instalador. Em execução local contra a publicação privada, ele confirmou a versão, o manifesto, o tamanho por HEAD e o hash integral em nove intervalos. O instalador em produção estava sem versão fixada e recusou acesso anônimo com HTTP 404. O site institucional respondeu HTTP 200. Não foram usados simulador ou iPhone físico. Continuam pendentes a instalação autenticada e a confirmação de um envio novo pelo aparelho.

### Photomark 0.1.128 (154) · sessão de captura e compartilhamento

Ao sair da câmera ou enviar o app para segundo plano, o contador e o leque da sessão são limpos. A miniatura da última foto permanece. Uma captura que termine após a saída não integra a sessão seguinte. O toque no botão abre a galeria e não depende da conclusão da captura. Ao segurar, a bandeja mostra os itens da sessão ou a última foto, com opção de desmarcar. A seleção na galeria usa a mesma revisão antes de preparar o compartilhamento.

O código de aplicativo é `b378ddd`, com empacotamento `38bcc9067e0d300a2eaf21b2469ee809dc32ea4b`. O [CI](https://github.com/Sagittaryuz/photomark/actions/runs/49790759707) aprovou 54 testes Swift e a compilação para iPhone. Testes locais cobriram a limpeza da sessão, retorno tardio e a filtragem de oito, três e zero itens. A distinção entre toque e pressão longa foi conferida no código. O comportamento físico de gestos, apresentação da bandeja e captura em andamento ainda não foi testado no iPhone.

A [versão privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.128-build154) foi publicada em 16/12/2026. O IPA tem 72.107.207 bytes e SHA-256 `8f5d2842716f349276097e55d7f6ba4e66062cb51da86598f44450419683463a`. Os três executáveis e assinaturas foram conferidos, com perfis e direitos iguais aos do 153. O instalador local consultou a publicação privada e validou manifesto, tamanho e hash integral. A produção recusou acesso anônimo. Instalação autenticada no iPhone não verificada.

### Photomark 0.1.129 (155) · botão da galeria

Na versão 154, o teste de interface tocou na miniatura e a tela permaneceu na câmera. O candidato usa controle nativo de toque e reconhecimento de pressão longa com cancelamento do toque. O teste em simulador aprovou abrir, fechar e reabrir Capturas, pressão longa sem foto e medidas iguais às do botão de inversão. A captura visual mostra a miniatura circular, o perfil sem nome visível e o ícone de opções branco. A verificação de acessibilidade do perfil não foi concluída devido ao alerta de câmera indisponível no simulador. A cor do aro com opção ativa e a seleção por pressão longa com fotos ainda exigem validação no iPhone.

O [CI para aparelho](https://github.com/Sagittaryuz/photomark/actions/runs/49914784258) aprovou 54 testes e a compilação. No [teste de interface](https://github.com/Sagittaryuz/photomark/actions/runs/49917992538), três dos quatro testes focados passaram. O teste geral de notícias falhou por esperar a versão antiga 0.1.108. Código `93f6562a0051784b641666ae6696bfef5a2d27dd`, empacotamento `0a551f435257a43e29b6e2e8d7943ed49888413a`.

[Release privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.129-build155), IPA de 72.088.030 bytes, SHA-256 `f062b0c7906cbabc5df522c3841ba3aa63cf78feef5e1ab8efcecf024db8b66f`. Código e assinaturas dos três componentes conferidos, com perfis e direitos iguais aos do 154. O instalador local confirmou manifesto, tamanho e hash integral da publicação. O instalador de produção estava sem versão fixada e recusou acesso anônimo. Instalação e gestos no iPhone físico não verificados.

### Photomark 0.1.130 (156) · alternância de carimbos

No teste com perfis fictícios, o botão da versão 155 permaneceu em Padrão após o toque. O controle da câmera usa agora o mesmo reconhecimento nativo de toque e pressão longa já empregado pela miniatura da galeria. Um toque seleciona a próxima referência com seu escopo pessoal ou empresarial; a pressão longa abre o menu sem trocar o perfil. A seleção manual e as regras de localização existentes foram preservadas.

O [CI para iPhone](https://github.com/Sagittaryuz/photomark/actions/runs/50376074722) compilou o aplicativo e aprovou 57 testes, incluindo os cenários de perfil único, colisão de identificadores entre origens e revogação de perfil empresarial. No [teste de interface](https://github.com/Sagittaryuz/photomark/actions/runs/50376199265), passaram os três casos focados de alternância, pressão longa e abertura/reabertura da galeria. A suíte geral nesse mesmo teste teve 442 aprovações e uma falha preexistente: `ReleaseNewsTests.testNewsBelongsToCurrentVersionOnly` ainda espera a versão 0.1.108; a mesma falha apareceu na comparação com a versão 155. Código `be902c31519269f0b79b5541c5cc310b2838466d`, empacotamento `3e981158480797aa4fc0861e629c39d56c4002d7`.

A [release privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.130-build156) contém o IPA de 72.078.222 bytes com SHA-256 `bce6a8956b8fd6836410caaeaf881e3ce28045ca792d8fdfe4f88f55bec37fa0`. O aplicativo e as duas extensões tiveram código e assinaturas conferidos contra o candidato, mantendo perfis e direitos da versão 155. O instalador executado localmente com a release privada confirmou versão, manifesto e hash integral; a rota pública recusou acesso anônimo. A instalação, os gestos físicos e a consulta autenticada ao atualizador no iPhone não foram verificados.

### Photomark 0.1.131: Hoje e histórico no mapa

Capturas abre em Hoje; ao entrar no Mapa ou voltar às Capturas, a data volta
para o dia local atual. O calendário continua aceitando outros dias e
intervalos durante a visita; a virada do dia só atualiza o filtro automático.
No mapa, pressione um ponto ou foto para ver na faixa inferior o histórico
com coordenadas naquela área, sem limite de data ou mudança dos marcadores
do mapa. Os filtros de perfil, origem, conta e status de envio continuam
valendo e as permissões do acervo privado permanecem necessárias.

Verificar no iPhone com fotos de datas diferentes no mesmo local: o mapa
inicial só mostra Hoje; manter pressionado mostra as datas anteriores e
tocar na miniatura abre a foto. Testar também uma região sem fotos de hoje,
troca de perfil, retorno à Galeria e virada de meia-noite.

### Photomark 0.1.132: ações de foto no mapa

No Mapa, capturas normais continuam no visualizador completo. Se um item
do acervo privado também possui uma cópia carimbada disponível no
Photomark do iPhone, o mapa pode abrir essa cópia para compartilhar, editar
ou acessar Mais opções. A associação exige o mesmo UUID de captura e a
mesma organização autorizada; o arquivo privado não é adicionado como
origem alternativa. Sem cópia válida, exibe “Acervo privado · somente
leitura” e Informações. O app não altera as permissões da organização.

### Photomark 0.1.133: revisão de papéis nas fotos

| Superfície | Membro regular | Proprietário ou administrador verificado |
| --- | --- | --- |
| Capturas, Mapa, Favoritos e visores de cópias organizacionais | Ver, consultar informações e compartilhar o que já pode abrir; sem editar, recarimbar ou excluir | Pode editar e mover cópias gerenciáveis para a lixeira; edição salva cópia sem mudar de organização |
| Seleção em lote e Lixeira | Sem excluir nem restaurar cópias organizacionais | Excluir ou restaurar cópias compatíveis; a seleção mista não apaga parcialmente por falta de permissão conhecida |
| Organização e acervo privado exibido no mapa | Compartilhar e informações onde o servidor já autoriza leitura; nenhuma mudança no alcance do acervo | Compartilhar e editar cópia; a exclusão de arquivos vistos exclusivamente pelo catálogo privado não é oferecida sem um caminho remoto seguro |
| Câmera e fotos pessoais | Captura, seleção do perfil pessoal e ações pessoais preservadas | Mesmos comportamentos |

A aba Organizações confere a associação atual ao baixar uma foto. O acervo
legado conserva o vínculo exclusivo de leitura do proprietário. Não
transforme um item desse acervo em uma referência com gravação, não
altere ACLs e não publique links ao compartilhar: a interação usa a
folha do iOS e cópia temporária protegida. A exclusão do original remoto
de equipe ou legado exige um endpoint e um contrato de restauração do
provedor; o botão deve continuar oculto nesse caso. A regra não impede
operações que o próprio provedor permita fora do Photomark.

Valide proprietário, administrador, membro regular, conta revogada e
troca de organização. Confira Mapa, Capturas, Favoritos, galeria da
organização, detalhes, menus, seleção mista, lixeira e preservação
das fotos pessoais. Use somente imagens sintéticas nos testes.

### Photomark 0.1.134 (160): validação antes de assinar

O candidato 159 compilou para aparelho, mas a validação do simulador não
passou. As novidades ainda estavam associadas à 0.1.108 e o XCUITest do
editor não identificou por identificador os botões reais Voltar e Salvar
que apareceram no relatório. A revisão 160 atualiza as novidades sobre
Hoje, histórico e permissões, exercita os botões por seus rótulos visíveis
e evita que a apresentação de novidades cubra a câmera nos testes DEBUG
não relacionados ao aviso. Os testes continuam verificando altura,
toque, posição e navegação; a folha real de novidades não é modificada
fora do conteúdo. Nenhuma alteração de permissões em relação ao 159.

### Photomark 0.1.135: tela acordada e câmera bloqueada

A câmera principal pede ao iOS para manter a tela acordada enquanto o aplicativo está ativo e o visor está aberto ou há gravação em andamento. Ao sair da câmera ou ir ao segundo plano, restaura o temporizador. A extensão de captura bloqueada não usa `UIApplication.shared`; a política de energia nessa extensão permanece sob o sistema. A marca do cabeçalho, os controles circulares e a bandeja de opções compartilham os mesmos componentes visuais da câmera principal. A galeria anterior continua protegida por autenticação; selecionar vídeo na extensão solicita a abertura do modo vídeo após desbloquear, sem iniciar gravação. Não atribuir captura a perfil ou destino empresarial sem vínculo confirmado.

O código do aplicativo é `c65152a3a127c959a80dc3deeae7ec66dd0acfae`. O [CI para iPhone](https://github.com/Sagittaryuz/photomark/actions/runs/50813875741) compilou o pacote e aprovou 62 testes Swift. No [CI complementar](https://github.com/Sagittaryuz/photomark/actions/runs/50813874872), passaram seis testes de interação e 450 testes nativos no simulador. A captura de tela de um teste da câmera mostra o alerta de permissão do simulador; ela não valida a aparência da extensão bloqueada no iPhone. A execução complementar terminou com sucesso.

A [release privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.135-build161) contém 72.327.789 bytes, SHA-256 `68ab141a0b8cdea81501ea2b7844d78a7c52ea9744513c88f9340c8ecdf6e78e`. As assinaturas e o código dos três executáveis foram conferidos frente ao pacote compilado, e direitos e perfis coincidem com a versão 160. O instalador executado localmente consultou a release publicada e validou manifesto, tamanho, nove intervalos e hash integral; a rota de produção recusou acesso anônimo. Sem teste físico de instalação, aparência, gestos ou tempo de tela no iPhone, nem consulta autenticada do aparelho ao atualizador.

### Compatibilização da câmera bloqueada, cache e sincronização · candidata 0.1.136 (162)

Quando não é possível comprovar o perfil e completar o carimbo na extensão, a foto é importada sem destino de nuvem e fica em **Configurações → Armazenamento → Fotos a confirmar**. A pessoa escolhe o perfil e o destino expressamente. A opção empresarial só prossegue depois de confirmar conta, organização, papel e armazenamento; a tela informa o alcance da foto. A opção pessoal é local e Padrão continua sem carimbo. O original e a cópia anterior ficam preservados; a confirmação pode ser retomada sem duplicar a fila. Antes de gerar um resultado ou registro, é possível cancelar a escolha e selecionar outro perfil. Registros antigos sem origem comprovada não são automaticamente associados.

A engrenagem solicita abertura das configurações após autenticação. A miniatura da extensão representa somente fotos da sessão bloqueada; grade e espelhamento frontal usam preferências compatíveis, sem revelar a galeria anterior. O botão físico respeita a bandeja aberta. Recursos indisponíveis na extensão continuam na câmera completa; vídeo solicita desbloqueio e não inicia gravação sozinho. Falha de autenticação pode incluir cancelamento e não é interpretada como perda de captura.

Cache do acervo privado é limitado a 4 GB e 2.048 itens, sujeito ao espaço disponível e à limpeza do iOS; não é backup nem garantia de permanência. A cópia offline pessoal é uma escolha separada. O acervo empresarial continua exigindo autorização vigente, inclusive quando os bytes estão em cache. O estado de sincronização apresenta somente causas identificadas e o resultado da última tentativa de agendamento; o iOS decide quando executar. Filas e originais permanecem a fonte de verdade.

O projeto continua em Swift 5. O cancelamento de exportação de vídeo fica isolado no ator que possui a sessão; o trabalho de exportação continua assíncrono, sem remover o original. A migração para Swift 6 deve ser feita por componentes, acompanhada de compilação estrita e testes de vídeo e localização.

Em cada organização, **Armazenamento** reúne a escolha de Google Drive ou OneDrive e as preferências deste iPhone. A conexão corporativa continua separada das contas pessoais: somente o responsável configura o provedor da equipe, e cada membro conecta a própria conta ao provedor autorizado. As preferências de cópia no Photomark e no Fotos ficam vinculadas à pessoa e à organização e valem para novas fotos com o aparelho desbloqueado. Fotos antigas e filas existentes não são alteradas por mudar a preferência.

Ao mudar o provedor para capturas futuras, as referências já verificadas continuam ligadas ao provedor e à conta em que cada foto foi gravada. A galeria só apresenta uma referência quando o serviço confirma autor, organização, provedor, vínculo de armazenamento e versão da captura; não move arquivos nem interpreta a seleção atual como origem das fotos anteriores. A perda do vínculo anterior impede a leitura até sua recuperação.

O acervo privado legado revisado do proprietário continua ligado à pasta Google verificada mesmo se a organização escolher OneDrive para novas fotos. A disponibilidade desse acervo é conferida separadamente e não amplia sua audiência: proprietário, organização, conta, pasta, perfil e manifesto aprovados continuam obrigatórios.

Ao optar por não manter a cópia no Photomark, a limpeza das próximas capturas só começa depois de verificar integralmente o original e a foto carimbada na nuvem, a leitura na galeria, a identidade e o armazenamento da organização, as demais filas e a cópia no Fotos quando solicitada. Os arquivos são liberados de forma retomável; uma falha mantém o que ainda está no aparelho. A opção depende de manter o original sem carimbo na configuração geral, pois a limpeza exige comprovar as duas versões. A leitura na nuvem permanece restrita ao autor para o original e a referência privada; cache é separado de cópia offline permanente e pode ser removido pelo iOS.

Matriz de aceite para cada versão candidata, distinguindo simulação de aparelho físico:

| Ambiente ou recurso | Verificação necessária |
| --- | --- |
| iOS 17, iPhone pequeno e grande | Câmera principal, galeria, localização e permissões; extensão bloqueada não disponível. |
| iOS 18 e versão atual, iPhone compatível | Tela bloqueada, autenticação/cancelamento, botão físico, controles, captura e confirmação de origem. |
| Acessibilidade | VoiceOver, texto ampliado, rolagem e redução de movimento nas telas alteradas. |
| Câmeras e mídia | Frontal/traseira, espelhamento, zoom, resolução oferecida, foto e vídeo; comparar resultado real sem prometer megapixels fixos. |
| Rede e contas | Retomada com rede intermitente, troca/revogação de conta e destino, fila idempotente e cópias preservadas. |

Nenhum desses itens deve ser registrado como verificado em hardware somente por compilação ou teste sintético.

### Publicação 0.1.136 (162)

O código do aplicativo é `a098548f1e9c53c011e3fd8f8761f1e51101d815`. O [CI para iPhone](https://github.com/Sagittaryuz/photomark/actions/runs/50871463888) passou com 106 testes Swift e compilação para aparelho, sem simulador. O [CI do serviço](https://github.com/Sagittaryuz/photomark/actions/runs/50866155131) aprovou 217 testes de contrato, 16 transações sintéticas do Firestore e uma verificação de negação de acesso. As provas de troca de provedor incluem 783 fotos sintéticas no acervo privado e cenários de titular, organização e credencial incompatíveis. Essas provas não utilizaram fotos reais.

A [release privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.136-build162) contém 72.680.523 bytes e SHA-256 `be6717fc4d61df86f8165e9b8f94e0a18cc0328ce57e8bddf6c2d13cdb63150f`. Os recursos e as seções dos três executáveis assinados foram comparados ao pacote compilado; versão, perfil, direitos, certificado e páginas assinadas foram conferidos com a versão anterior. O instalador executado localmente consultou a release publicada e conferiu manifesto, tamanho, intervalos e hash integral; o serviço de produção recusou acesso anônimo. O serviço empresarial atualizado usa os mesmos bindings e runtime anteriores e recusou acessos anônimos às cinco rotas verificadas.

A pasta Google e uma amostra de metadados foram verificadas diretamente no provedor. A nova leitura empresarial autenticada, a liberação de cópia local, a instalação pelo atualizador autenticado, as câmeras, gestos, aparência e acessibilidade ainda não foram verificadas no iPhone físico. A compilação com verificações estritas ainda mostra avisos de concorrência: o projeto permanece em Swift 5 e não deve ser apresentado como migrado integralmente para Swift 6.

### Photomark 0.1.138 (164): informações em português

A data da ficha de fotografia passa por formatação explícita em português brasileiro; a localidade também é aplicada à hierarquia principal e à extensão de câmera bloqueada. A descrição de lentes traduz termos conhecidos e formata números somente para apresentação, preservando metadados e arquivos originais. Mensagens de câmera, conexão e armazenamento receberam os ajustes descritos nas novidades da versão.

O código distribuído é `2ceb77d6c2f1ae8ecb5fe6e1bbc4331c78f68833`. O [CI para iPhone](https://github.com/Sagittaryuz/photomark/actions/runs/51873856579) passou 111 testes e compilou o IPA para aparelho. O [CircleCI do código distribuído](https://app.circleci.com/pipelines/circleci/XT3xgNEDZ3BfEEHiPZRxC8/e0f68c27-e375-442c-b9c1-02b8732df87b/1/details?useNewPipelines=true) também concluiu testes e compilação. No [teste complementar de interface](https://app.circleci.com/pipelines/circleci/XT3xgNEDZ3BfEEHiPZRxC8/e0f68c27-e375-442c-b9c1-02b8732df87b/4/details?useNewPipelines=true), dois testes passaram em simulador: a ficha sintética em dispositivo configurado em inglês, com rolagem e reabertura, e a navegação de configurações, câmera, perfis, armazenamento, sincronização, cache, contas, preferências e Sobre. O primeiro toque de configurações pode ser consumido por alertas iniciais do simulador; a repetição registra explicitamente esse caso. Outras telas não foram todas verificadas visualmente.

A [release privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.138-build164) contém IPA assinado de 72.734.792 bytes e SHA-256 `e48155892c41e37f721321204a4e2c86d1104b47c9ed6a559e04f8059b0ef1e0`. Código, recursos, assinaturas, perfil e direitos foram comparados com o candidato e a versão anterior. O instalador local consultou a release, confirmou manifesto, tamanho e nove intervalos e verificou o hash integral; a rota pública de produção recusou acesso anônimo. A consulta autenticada de produção, a instalação e a aparência no iPhone físico não foram verificadas nesta entrega.

A imagem informada pelo usuário mostra 3024 × 4032 pixels, cerca de 12 MP; a câmera frontal do iPhone 17 Pro é anunciada pela Apple com até 18 MP. A captura escolhe a maior dimensão declarada pelo formato ativo, mas isso não prova o tamanho resolvido nem que um formato de 18 MP estivesse disponível com o mesmo enquadramento. É necessário comparar, no aparelho, formato, lente, zoom, dimensão resolvida pelo callback e arquivo final; não trocar de lente ou enquadramento silenciosamente para atingir um número fixo.

### Diagnóstico frontal 0.1.140 (166)

A [comparação experimental](FRONT-CAMERA-PROBE.md) foi publicada no atualizador privado para um teste optativo no iPhone. Ela não altera a captura normal, não salva as imagens do teste e não muda o armazenamento. O código do aplicativo é `c9b68c41960f486e3ee369a7af57afb3aea45886`; o [CI para aparelho](https://github.com/Sagittaryuz/photomark/actions/runs/51895782745) concluiu 119 testes Swift e a compilação sem simulador. O IPA assinado contém 72.867.370 bytes e SHA-256 `18ec0656b18844449ab061eba4b93e214d54b721559763f8e98ff4c47a77ecdb`; assinatura, permissões e código foram conferidos. O instalador foi exercitado localmente com a [release privada](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.140-build166), verificando manifesto e hash integral; a rota de produção recusou acesso anônimo. A instalação, a comparação de enquadramento e o resultado em 18 MP no iPhone ainda não foram confirmados.

### Diagnóstico frontal 0.1.141 (167)

O teste físico da 166 recebeu 12,19 MP nas duas configurações e o responsável relatou enquadramentos diferentes. A [comparação 167](FRONT-CAMERA-PROBE.md) investiga correção geométrica, preset automático e processamento diferido, sem alterar a captura normal nem declarar que 18 MP foi alcançado. O código é `1a3ef3a0ab64a02a8e49951617915021a4c03484`; testes nativos e compilação para aparelho passaram no CircleCI, sem simulador. A release privada contém o IPA assinado de 72.875.984 bytes, SHA-256 `e23a2acd53d058be1b64a9b1255eb7b42fbae472623a6bed62dad5f378e9879b`. Assinatura, conteúdo e fluxo local do instalador foram conferidos. A consulta autenticada, a instalação da 167 e os novos resultados físicos ainda não foram confirmados.
