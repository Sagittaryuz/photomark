# Evidência de desempenho

## Leitura da fila de envios

- Revisão testada: `de26092`; teste `CloudArchiveJournalTests.testPendingSnapshotKeepsUnreadableEntriesAndMatchesTwoPassBaseline`.
- Ambiente: simulador iOS executado no GitHub Actions, com 122 registros sintéticos, incluindo um concluído e um ilegível; três repetições no mesmo processo e sobre os mesmos arquivos.
- Método anterior, com duas leituras dos registros: 0,166601 s no total das três repetições.
- Método atual, com uma leitura por registro: 0,060750 s no total das três repetições, aproximadamente 63,5% menos tempo nessa amostra.
- O teste também comparou as filas e os registros legíveis produzidos pelos dois métodos, incluindo o tratamento do registro ilegível.
- Fonte: execução [46792995684](https://github.com/Sagittaryuz/photomark/actions/runs/46792995684), artefato privado `momentra-stamp-previews`, anexo `queue-snapshot-benchmark`.
- Os 344 testes nativos dessa execução passaram. A execução geral falhou em um teste de interface ao abrir a busca do mapa; uma nova validação foi iniciada após ajustar a espera de prontidão do controle.

O teste é uma medição pontual de uma operação específica. A ordem dos métodos não foi alternada e o cache do sistema pode influenciar a comparação. Não demonstra melhora de abertura da galeria, fluidez, consumo de bateria ou tempo de envio no iPhone físico; essas medições continuam pendentes.
