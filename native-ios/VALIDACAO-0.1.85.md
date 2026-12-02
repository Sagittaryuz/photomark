# Estado da validação — 0.1.85 (108)

Este documento registra evidências e pendências; não é uma aprovação de publicação.

| Requisito | Evidência disponível | Validação ainda necessária |
| --- | --- | --- |
| Painel de envios por destino | `CloudSyncOverview` e `CloudSyncOverviewTests` distinguem confirmados, pendentes e registros incertos. | Conferir contas e estados reais no iPhone. |
| Retomada de envios | Filas persistentes, testes de entregas e `CloudNetworkMonitorTests`; `CloudUploadProgressTests` cobre envios simultâneos. | Interromper e retomar envios reais, inclusive após fechamento do app, sujeito às regras do iOS. |
| Perfil ativo | Identificação no visor e testes de seleção e mudança de perfil em `ProfileLocationRulesTests`. | Conferir aparência e comportamento no aparelho. |
| Filtros na galeria e no mapa | `UnifiedGallery` usa a mesma projeção filtrada no mapa; `GalleryDuplicateTests` cobre identidade, destino e estado. | Exercitar filtros com biblioteca real e conferir o gesto de busca de todas as datas. |
| Gestos e orientações | Aviso inicial de seleção e testes de interface da galeria e do mapa. | Confirmar toque, pressão e arraste no aparelho; uma rodada registrou falha intermitente ao abrir a busca do mapa. |
| Cache | `GalleryThumbnailCacheTests` cobre limpeza de prévias, reuso e preservação de outros arquivos. | Verificar uso e recuperação no aparelho, sem excluir originais. |
| Permissões corporativas | Execução [46791492517](https://github.com/Sagittaryuz/photomark/actions/runs/46791492517): contratos, transações e regras emuladas passaram. | Validar convites, acesso e entrega com duas contas reais, sem presumir sucesso do emulador. |
| Desempenho | Comparação da leitura de fila registrada em [VALIDACAO-DESEMPENHO.md](VALIDACAO-DESEMPENHO.md). | Medir abertura, fluidez, bateria e rede no iPhone, se esses resultados forem alegados. |
| Ação do Fotos | Extensão e importação com seleção de perfil; inspeção do pacote e testes anteriores documentados em [ACAO-FOTOS.md](ACAO-FOTOS.md). | Provisionamento de grupo exclusivo, assinatura compatível, visualização da ação e teste completo no aparelho. |

A execução [46791033315](https://github.com/Sagittaryuz/photomark/actions/runs/46791033315), anterior à mudança do nome e símbolo da ação, terminou com 344 testes nativos e 5 testes de interface aprovados no simulador. A execução [46792995684](https://github.com/Sagittaryuz/photomark/actions/runs/46792995684) teve 344 testes nativos aprovados, mas falhou no teste de interface de busca do mapa; a medição da fila foi extraída dessa execução. Não extrapolar os resultados de uma revisão para alterações posteriores sem nova validação.

A candidata 0.1.85 (108) da execução [46797778420](https://github.com/Sagittaryuz/photomark/actions/runs/46797778420) também passou em 344 testes nativos e 5 testes de interface no simulador, incluindo o cenário de fotos sobrepostas no mapa. Esse resultado é anterior à inclusão do símbolo e nome da ação e à alteração da espera no teste de busca do mapa; as revisões posteriores exigem resultados próprios.

A execução [46799513688](https://github.com/Sagittaryuz/photomark/actions/runs/46799513688), com a espera de prontidão da busca do mapa ajustada, terminou com 344 testes nativos e 5 de interface aprovados. É uma rodada aprovada após uma falha intermitente anterior; isso não comprova, isoladamente, que a interação esteja livre de falhas em outros simuladores ou no iPhone. Ela também é anterior à inclusão do símbolo e à identificação de organizações no painel.

A execução [46801266006](https://github.com/Sagittaryuz/photomark/actions/runs/46801266006), com o nome e símbolo da ação, passou em 344 testes nativos e 5 de interface e inspecionou o pacote sem assinatura. Ela é anterior à identificação de organizações no painel e não comprova o funcionamento da extensão no iPhone.

As capturas `Configurações principais` e `Configurações - Armazenamento` do artefato privado `settings-ui-attachments` da execução 46791033315 foram conferidas visualmente: as opções de sincronização e cache estão visíveis e legíveis no tamanho registrado. A captura usa dados de teste e não demonstra o estado de contas reais nem a aparência em todos os tamanhos de tela.

Publicação depende de testes aplicáveis, assinatura verificável com a mesma identidade instalada e confirmação do atualizador. Permanecem pendentes validações físicas e de duas contas; não desinstalar o app nem alterar ou excluir fotos para testar.

A execução [46803844105](https://github.com/Sagittaryuz/photomark/actions/runs/46803844105), da revisão de código a59e7e6, concluiu a compilação para iPhone e passou em 345 testes nativos e 5 de interface no simulador. O pacote permanece sem assinatura; não comprova funcionamento no iPhone nem resolve a falha intermitente anteriormente observada na busca do mapa.
