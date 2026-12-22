# Vídeo empresarial

O bloqueio anterior impedia iniciar qualquer vídeo quando um perfil empresarial estava ativo. A gravação salva o arquivo em `Videos`, conserva em disco protegido a receita de composição e registra na fila o perfil, titular, organização, provedor e identidade de armazenamento da captura. O processamento só aceita um vídeo legível com faixa de vídeo e, quando há carimbo, uma saída com duração e áudio consistentes. A composição usa a receita da gravação, mesmo após reinício do aplicativo.

O envio reaproveita a fila empresarial, o protocolo retomável e a verificação do armazenamento configurado. Cada variante tem uma identidade estável; o servidor revalida a organização, a conta e a permissão. O arquivo só é marcado como confirmado após verificação da identidade e dos bytes no provedor. Os endpoints de fotos e RDO não listam nem abrem estes vídeos. Não são usadas contas pessoais como destino implícito.

Um vídeo em andamento ou pendente não pode ser movido para a lixeira pelo aplicativo. A cópia local é mantida depois da confirmação, mesmo quando a preferência empresarial de cópia local estiver desligada: o serviço de leitura da galeria ainda é restrito a fotos e não comprova a recuperação de vídeo. Fotos mantêm seu comportamento anterior. Cada arquivo enviado tem limite de 5 GiB; um vídeo maior permanece local e gera aviso. O iOS decide as janelas de execução em segundo plano.

Os testes de fila usam bytes sintéticos e diretório temporário. A validação de arquivo usa filmes sintéticos gerados no macOS. Os contratos e o Firestore emulado exercitam retomada, idempotência e isolamento. A compilação para aparelho e testes sintéticos não comprovam gravação, carimbo ou envio reais no iPhone.
