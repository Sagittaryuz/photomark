# Vídeo empresarial

O bloqueio anterior impedia iniciar qualquer vídeo quando um perfil empresarial estava ativo. A gravação salva o arquivo em `Videos`, conserva em disco protegido a receita de composição e registra na fila o perfil, titular, organização, provedor e identidade de armazenamento da captura. O processamento só aceita um vídeo legível com faixa de vídeo e, quando há carimbo, uma saída com duração e áudio consistentes. A composição usa a receita da gravação, mesmo após reinício do aplicativo.

O envio reaproveita a fila empresarial, o protocolo retomável e a verificação do armazenamento configurado. Cada variante tem uma identidade estável; o servidor revalida a organização, a conta e a permissão. O arquivo só é marcado como confirmado após verificação da identidade e dos bytes no provedor. Os endpoints de fotos e RDO não listam nem abrem estes vídeos. Não são usadas contas pessoais como destino implícito.

Um vídeo em andamento ou pendente não pode ser movido para a lixeira pelo aplicativo. A cópia local é mantida depois da confirmação, mesmo quando a preferência empresarial de cópia local estiver desligada: o serviço de leitura da galeria ainda é restrito a fotos e não comprova a recuperação de vídeo. Fotos mantêm seu comportamento anterior. Cada arquivo enviado tem limite de 5 GiB; um vídeo maior permanece local e gera aviso. O iOS decide as janelas de execução em segundo plano.

Os testes de fila usam bytes sintéticos e diretório temporário. A validação de arquivo usa filmes sintéticos gerados no macOS. Os contratos e o Firestore emulado exercitam retomada, idempotência e isolamento. A compilação para aparelho e testes sintéticos não comprovam gravação, carimbo ou envio reais no iPhone.

## Validação e distribuição 0.1.137 (163)

- Aplicativo: commit `4eb3adc9a7b20165e5f424cb1b3d15a898c5f2c7`. O CI para aparelho 51068478880 usou o mesmo código, concorrência estrita e 109 testes macOS aprovados, inclusive arquivo MOV sintético e isolamento da fila, sem simulador.
- Serviço: 224 contratos Node e 17 transações sintéticas do Firestore, mais uma validação de regras; o pacote exato também passou no teste de retomada do MOV contra o emulador. Worker Cloudflare `85530a4a-ee87-4179-9cf7-f9cd10c8ce9c` a 100%; versão anterior `74215e51-3b0a-42af-8542-836fcb3542c2` preservada para retorno. Rotas de organização e reserva recusaram acesso anônimo.
- [Release privada 0.1.137 (163)](https://github.com/Sagittaryuz/momentra-distribution/releases/tag/native-ios-v0.1.137-build163): 72.725.641 bytes, SHA-256 `b915f0cf4512d10044c6d76084c3cb75c394d6fbf36bd0457e4c17a90184d485`. Identidades e direitos assinados e seções de código conferidos contra o pacote compilado e a versão anterior. O instalador local verificou manifesto, intervalos e hash integral; acesso anônimo ao serviço de produção foi recusado.
- A consulta autenticada ao atualizador implantado, instalação, gravação, exportação e envio de um vídeo real no iPhone não foram verificados nesta validação. O teste local do instalador usou credencial própria, não prova a credencial configurada no Worker.
