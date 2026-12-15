# Armazenamento compartilhado Google Drive

O aplicativo usa o destino empresarial confirmado pelo servidor. Cada captura fica vinculada ao titular, à organização, ao provedor e à pasta confirmada na reserva. O acervo histórico privado continua separado das reservas de envio e da listagem compartilhada.

## Retomada e recibos

- A sessão do Drive pode conter parâmetros adicionais de transporte. Antes de salvar o endereço canônico, confirme o host, o caminho e o identificador, depois verifique a posição com uma consulta sem bytes. Uma resposta incerta não justifica criar outro arquivo.
- Ao concluir o último bloco, grave primeiro o ID remoto em `verifying`. A mesma requisição autenticada confere novamente o vínculo, as permissões, o marcador de criação, o tamanho e o SHA-256. Só então devolva `verified`. Se houver interrupção, uma nova reserva idêntica retoma a conferência pelo ID gravado. O cliente antigo ainda pode chamar a verificação explícita.
- O Worker mantém a mesma operação com `waitUntil` dentro da janela oferecida pela plataforma. Um bloco que ainda está no aparelho depende da retomada da fila no iOS.
- As cinco leituras do destino usam um único `batchGet` dentro de cada transação. Compare os caminhos completos porque a ordem das respostas pode mudar. Exija resultado explícito por documento e recuse repetições, omissões e outras organizações. Não reutilize uma autorização entre transações.

No emulador Firestore, uma entrega sintética em três blocos passou de 88 para 44 requisições ao Firestore, mantendo 66 documentos lidos. A mediana de sete entregas passou de 1.758,2 ms para 605,5 ms com o provedor simulado. Na reprodução de 37 capturas com interrupções, duas verificações foram retomadas e dois envios parciais continuaram do ponto salvo. Duas passagens resultaram em 37 objetos, 37 recibos e zero bytes retransmitidos.

## Verificação de 15/12/2026

O serviço 4338928 recebeu todo o tráfego. Os 237 testes do pacote, 15 casos de integração e o teste de regras passaram. As nove rotas consultadas recusaram acesso anônimo. O inventário privado foi mantido fora do Git. Nos testes, passe explicitamente o perfil sintético ou `null` para evitar herdar a vinculação privada do pacote.

A conferência de produção comparou o conjunto inicial de capturas, a identidade de armazenamento de cada reserva, os recibos e os metadados dos arquivos. O último recibo do lote foi registrado às 17h43 BRT. Os 37 envios carimbados foram verificados com 37 IDs remotos distintos e 130.211.954 bytes ao todo. Nenhuma reserva desse lote ficou aberta. Preserve a distinção entre presença do arquivo, recibo no servidor e estado exibido no aparelho.

## Privacidade

- Usar uma pasta Photomark privada para a organização e conceder acesso somente à pasta individual do membro, nunca à pasta ancestral inteira. Verificar a lista completa de permissões e a identidade de cada destinatário antes e depois de conceder acesso. Se não for possível verificar, recusar a operação.
- Permissões de pastas se propagam para os descendentes. Pastas com acesso limitado podem desativar herança apenas quando o recurso e as capacidades da conta permitirem; não presumir que estejam disponíveis. Não modificar permissões ou pastas preexistentes do usuário para forçar a operação.
- Revogação deve retirar o acesso do membro e ser confirmada antes de declarar a operação concluída. Serializar modificações de permissões da mesma pasta, pois a API não suporta alterações simultâneas confiáveis.
- Não incluir tokens, nomes de arquivos, e-mails ou respostas brutas do provedor em logs. Não enviar convites em testes sem instrução explícita.

## Verificações de integração

1. Autorizar separadamente a conta Google da organização para os arquivos utilizados pelo aplicativo. Conferir o escopo `drive.file`, a identidade do proprietário e se pastas existentes foram explicitamente disponibilizadas ao aplicativo; esse escopo não dá acesso automático a todo o Drive.
2. Criar e verificar a hierarquia sem renomear ou mover fotos existentes. Identificar cada pasta por ID persistido e marcador de criação para evitar colisões. A pasta pessoal anterior permanece intacta.
3. Provisionar uma pasta por membro com acesso apenas do proprietário e do próprio membro, verificando permissões herdadas, diretas e paginação. Testar membros estrangeiros, revogação, falhas e respostas incertas.
4. Integrar envio, verificação de integridade, listagem, miniaturas e download no serviço Business com autorização por membro a cada operação. Não declarar upload concluído apenas pelo início da transferência.
5. Conectar a opção do aplicativo somente após testes de servidor, regras e dispositivos. O armazenamento atual em OneDrive deve permanecer acessível, inclusive durante eventual troca futura de conta.

Fontes oficiais: [propagação e gerenciamento de permissões](https://developers.google.com/workspace/drive/api/guides/manage-sharing), [pastas com acesso limitado](https://developers.google.com/workspace/drive/api/guides/limited-expansive-access), [escopos do Drive](https://developers.google.com/workspace/drive/api/guides/api-specific-auth) e [criação de permissões](https://developers.google.com/workspace/drive/api/reference/rest/v3/permissions/create).
