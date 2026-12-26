<#
.SYNOPSIS
    Stops the Realtek audio service from injecting its APOs (Audio Processing
    Objects) into audio endpoints that belong to other manufacturers.

.DESCRIPTION
    Typical symptoms:
      - USB / wireless headset with fluctuating gain, crackling or popping
      - Volume rising and falling on its own
      - Per-application volume control behaving erratically
      - The problem returns after every reboot, even once fixed
      - Uninstalling the headset software "fixes" it, at the cost of its features

    Cause:
    The Realtek Audio Universal Service walks the Windows audio endpoints and
    appends Realtek's APOs to the effects chain of devices that are not Realtek.
    Two audio processors then act on the same stream, producing the symptoms
    above.

    What this tool does:
      1. Detects the Realtek service automatically (its name varies by version)
      2. Lists the audio endpoints and flags the contaminated ones
      3. Cleans existing contamination, preserving THX / Dolby / etc.
      4. Applies a permanent block using the Windows "per-service SID" feature,
         denying write access to the Realtek service alone on that endpoint
      5. Reverts everything on request

    Nothing is uninstalled. Realtek onboard audio keeps working normally.

.PARAMETER Language
    Interface language: 'en' (English) or 'pt' (Portugues do Brasil).
    When omitted, the script guesses from the system culture and asks.

.PARAMETER Relaunched
    Internal. Marks the elevated copy the script starts of itself.

.EXAMPLE
    .\Fix-RealtekAPO.ps1
    .\Fix-RealtekAPO.ps1 -Language pt

.NOTES
    Needs administrator rights, and asks for them when started without.
    Registry backups (.reg) are written before any change.

    Tested on Windows 10 / 11 x64.
    Version: 1.2.0
    License: MIT
#>

[CmdletBinding()]
param(
    [ValidateSet('en', 'pt')]
    [string]$Language,

    [switch]$Relaunched
)

$ErrorActionPreference = 'Stop'

# Saved before anything else: at script level $Language and $script:Language are
# the same variable, so the default set below would overwrite the parameter.
$requestedLanguage = $Language

# ==============================================================================
#  LOCALIZATION
#
#  Every user-facing string lives in this table. Code, comments and identifiers
#  stay in English so the script remains maintainable by non-Portuguese readers.
#  Placeholders use the PowerShell -f operator: {0}, {1}, ...
# ==============================================================================

$script:Messages = @{

    # ---- language picker ----------------------------------------------------
    'lang.prompt'            = @{ en = 'Choose language / Escolha o idioma'; pt = 'Choose language / Escolha o idioma' }
    'lang.optionEn'          = @{ en = 'English'; pt = 'English' }
    'lang.optionPt'          = @{ en = 'Portugues (Brasil)'; pt = 'Portugues (Brasil)' }

    # ---- generic ------------------------------------------------------------
    'common.yes'             = @{ en = '[Y/n]'; pt = '[S/n]' }
    'common.yesNo'           = @{ en = '[y/N]'; pt = '[s/N]' }
    'common.pause'           = @{ en = '  Press ENTER to go back to the menu...'; pt = '  Pressione ENTER para voltar ao menu...' }
    'common.option'          = @{ en = 'Option'; pt = 'Opcao' }
    'common.cancelled'       = @{ en = 'Cancelled.'; pt = 'Cancelado.' }
    'common.error'           = @{ en = 'ERROR: {0}'; pt = 'ERRO: {0}' }
    'common.warning'         = @{ en = 'warning: {0}'; pt = 'aviso: {0}' }
    'common.empty'           = @{ en = '(empty)'; pt = '(vazio)' }
    'common.detecting'       = @{ en = '  Detecting service and audio devices...'; pt = '  Detectando servico e dispositivos de audio...' }
    'common.bye'             = @{ en = '  Goodbye.'; pt = '  Ate mais.' }

    # ---- administrator check ------------------------------------------------
    'admin.requesting'       = @{ en = '  Asking Windows for administrator rights. Choose Yes to continue.'; pt = '  Pedindo permissao de administrador ao Windows. Escolha Sim para continuar.' }
    'admin.opened'           = @{ en = '  The tool opened in a new window.'; pt = '  A ferramenta abriu em uma nova janela.' }
    'admin.denied'           = @{ en = '  Administrator rights were not granted, so nothing was changed.'; pt = '  A permissao de administrador nao foi concedida, entao nada foi alterado.' }
    'admin.deniedHint'       = @{ en = '  Open the tool again and choose Yes when Windows asks.'; pt = '  Abra a ferramenta de novo e escolha Sim quando o Windows perguntar.' }
    'admin.required'         = @{ en = '  ERROR: this script must be run as ADMINISTRATOR.'; pt = '  ERRO: este script precisa ser executado como ADMINISTRADOR.' }
    'admin.howTitle'         = @{ en = '  How to do it:'; pt = '  Como fazer:' }
    'admin.how1'             = @{ en = '    1. Close this window'; pt = '    1. Feche esta janela' }
    'admin.how2'             = @{ en = '    2. Right-click the Start menu'; pt = '    2. Clique com o botao direito no menu Iniciar' }
    'admin.how3'             = @{ en = '    3. Choose "Terminal (Admin)" or "PowerShell (Admin)"'; pt = '    3. Escolha "Terminal (Administrador)" ou "PowerShell (Admin)"' }
    'admin.how4'             = @{ en = '    4. Go to the script folder and run it again'; pt = '    4. Navegue ate a pasta do script e execute novamente' }
    'admin.policyHint'       = @{ en = '  If you get an execution policy error, run this first:'; pt = '  Se aparecer erro de politica de execucao, rode antes:' }

    # ---- menu ---------------------------------------------------------------
    'menu.question'          = @{ en = 'What do you want to do?'; pt = 'O que voce quer fazer?' }
    'menu.recommended'       = @{ en = 'recommended'; pt = 'recomendado' }
    'menu.hints'             = @{ en = '{0} or a number: choose   ENTER: confirm'; pt = '{0} ou numero: escolher   ENTER: confirmar' }
    'menu.hintsMore'         = @{ en = '{0} or a number: choose   ENTER: confirm   ESC: back'; pt = '{0} ou numero: escolher   ENTER: confirmar   ESC: voltar' }
    'menu.opt1'              = @{ en = 'See my devices'; pt = 'Ver meus dispositivos' }
    'menu.opt1Desc'          = @{ en = 'Shows which devices have the problem and which are protected.'; pt = 'Mostra quais dispositivos estao com problema e quais estao protegidos.' }
    'menu.opt2'              = @{ en = 'Clean only'; pt = 'So limpar' }
    'menu.opt2Desc'          = @{ en = 'Removes the Realtek effects without keeping them from coming back.'; pt = 'Remove os efeitos da Realtek, sem impedir que voltem.' }
    'menu.opt3'              = @{ en = 'Fix and protect'; pt = 'Corrigir e proteger' }
    'menu.opt3Desc'          = @{ en = 'Removes the Realtek effects and keeps them from coming back. Makes a backup first.'; pt = 'Remove os efeitos da Realtek e impede que voltem. Faz um backup antes.' }
    'menu.opt4'              = @{ en = 'Undo the protection'; pt = 'Desfazer a protecao' }
    'menu.opt4Desc'          = @{ en = 'Lets the Realtek service change the protected devices again.'; pt = 'Permite que a Realtek volte a alterar os dispositivos protegidos.' }
    'menu.groupOther'        = @{ en = 'Other options'; pt = 'Outras opcoes' }
    'menu.opt5'              = @{ en = 'Realtek service'; pt = 'Servico da Realtek' }
    'menu.opt5Desc'          = @{ en = 'Stop, disable or re-enable the service that causes the problem.'; pt = 'Parar, desativar ou reativar o servico que causa o problema.' }
    'menu.opt6'              = @{ en = 'Backups'; pt = 'Backups' }
    'menu.opt6Desc'          = @{ en = 'Shows the backups made by this tool and how to restore them.'; pt = 'Mostra os backups feitos por esta ferramenta e como restaurar.' }
    'menu.opt7'              = @{ en = 'About the problem'; pt = 'Sobre o problema' }
    'menu.opt7Desc'          = @{ en = 'Explains the cause, how the protection works and what to do if it fails.'; pt = 'Explica a causa, como a protecao funciona e o que fazer se ela falhar.' }
    'menu.opt8'              = @{ en = 'Portugues'; pt = 'English' }
    'menu.opt8Desc'          = @{ en = 'Muda o idioma para portugues.'; pt = 'Changes the language to English.' }
    'menu.opt9'              = @{ en = 'Restart the audio'; pt = 'Reiniciar o audio' }
    'menu.opt9Desc'          = @{ en = 'Applies the changes without restarting the PC.'; pt = 'Aplica as alteracoes sem reiniciar o PC.' }
    'menu.back'              = @{ en = 'Back'; pt = 'Voltar' }
    'menu.backDesc'          = @{ en = 'Goes back to the menu.'; pt = 'Volta para o menu.' }
    'menu.exit'              = @{ en = 'Exit'; pt = 'Sair' }
    'menu.exitDesc'          = @{ en = 'Closes the tool. The protection stays active.'; pt = 'Fecha a ferramenta. A protecao continua ativa.' }

    # ---- verdict: what is going on and what to do about it -------------------
    'verdict.affectedOne'    = @{ en = '1 device has the problem'; pt = '1 dispositivo com problema' }
    'verdict.affectedMany'   = @{ en = '{0} devices have the problem'; pt = '{0} dispositivos com problema' }
    'verdict.adviseBlock'    = @{ en = 'Realtek added its effects where it should not. Use "Fix and protect".'; pt = 'A Realtek colocou efeitos onde nao devia. Use "Corrigir e proteger".' }
    'verdict.adviseClean'    = @{ en = 'Realtek effects were left behind. Use "Clean only".'; pt = 'Sobraram efeitos da Realtek. Use "So limpar".' }
    'verdict.adviseNotHeld'  = @{ en = 'They are protected, but it did not hold. See "About the problem".'; pt = 'Ha protecao, mas ela nao segurou. Veja "Sobre o problema".' }
    'verdict.clean'          = @{ en = 'All good: no device has the problem'; pt = 'Tudo certo: nenhum dispositivo com problema' }
    'verdict.adviseLater'    = @{ en = 'If the sound gets bad again, come back here and check.'; pt = 'Se o som voltar a ficar ruim, volte aqui e confira.' }
    'verdict.protectedCount' = @{ en = 'Protected devices: {0}'; pt = 'Dispositivos protegidos: {0}' }
    'verdict.noService'      = @{ en = 'No Realtek audio service on this PC'; pt = 'Nao ha servico de audio da Realtek neste PC' }
    'verdict.adviseNoService' = @{ en = 'This tool does not apply to it'; pt = 'Esta ferramenta nao se aplica a ele' }

    # ---- diagnosis ----------------------------------------------------------
    'diag.title'             = @{ en = 'MY DEVICES'; pt = 'MEUS DISPOSITIVOS' }
    'diag.hints'             = @{ en = 'D: technical details   ENTER: back to the menu'; pt = 'D: detalhes tecnicos   ENTER: voltar ao menu' }
    'diag.hintsDetails'      = @{ en = 'ENTER: back to the devices'; pt = 'ENTER: voltar aos dispositivos' }
    'diag.detailsTitle'      = @{ en = 'TECHNICAL DETAILS'; pt = 'DETALHES TECNICOS' }
    'diag.detailsNote'       = @{ en = '  Include this screen when reporting a problem. It shows the names of your devices, so review it first.'; pt = '  Inclua esta tela ao relatar um problema. Ela mostra os nomes dos seus dispositivos, entao revise antes.' }
    'diag.toolVersion'       = @{ en = '    Tool version  : {0}'; pt = '    Versao       : {0}' }
    'diag.inactiveNote'      = @{ en = '  Devices that are not connected change nothing for now, but the problem comes with them once they are. "Fix and protect" already takes care of them.'; pt = '  Dispositivos que nao estao conectados nao atrapalham agora, mas o problema vem junto quando forem usados. "Corrigir e proteger" ja cuida deles.' }
    'diag.serviceName'       = @{ en = '    Internal name : {0}'; pt = '    Nome interno : {0}' }
    'diag.serviceDisplay'    = @{ en = '    Display name  : {0}'; pt = '    Exibicao     : {0}' }
    'diag.serviceState'      = @{ en = '    State         : {0} / {1}'; pt = '    Estado       : {0} / {1}' }
    'diag.serviceSid'        = @{ en = '    Service SID   : {0}'; pt = '    SID          : {0}' }
    'diag.serviceMissing'    = @{ en = '    No Realtek audio service was found on this machine.'; pt = '    Nenhum servico de audio Realtek encontrado nesta maquina.' }
    'diag.sidNone'           = @{ en = 'none (the block cannot work until it is enabled)'; pt = 'nenhum (o bloqueio nao funciona ate ser ativado)' }
    'diag.sidUnrestricted'   = @{ en = 'unrestricted'; pt = 'irrestrito' }
    'diag.sidRestricted'     = @{ en = 'restricted'; pt = 'restrito' }
    'diag.blockActive'       = @{ en = '    block active: '; pt = '    bloqueio ativo: ' }
    'diag.blockYes'          = @{ en = 'YES'; pt = 'SIM' }
    'diag.blockNo'           = @{ en = 'no'; pt = 'nao' }
    'diag.noFxChain'         = @{ en = '    (this endpoint has no effects chain yet)'; pt = '    (este endpoint ainda nao tem cadeia de efeitos)' }

    # ---- endpoint labels ----------------------------------------------------
    'ep.output'              = @{ en = 'output'; pt = 'saida' }
    'ep.input'               = @{ en = 'input'; pt = 'entrada' }
    'ep.colKind'             = @{ en = 'Type'; pt = 'Tipo' }
    'ep.colName'             = @{ en = 'Name'; pt = 'Nome' }
    'ep.colDevice'           = @{ en = 'Device'; pt = 'Dispositivo' }
    'ep.colStatus'           = @{ en = 'Status'; pt = 'Situacao' }
    'ep.affected'            = @{ en = 'problem'; pt = 'com problema' }
    'ep.affectedBlocked'     = @{ en = 'problem, even protected'; pt = 'com problema, mesmo protegido' }
    'ep.protected'           = @{ en = 'protected'; pt = 'protegido' }
    'ep.isRealtek'           = @{ en = 'Realtek, normal'; pt = 'Realtek, normal' }
    'ep.contaminated'        = @{ en = 'CONTAMINATED'; pt = 'CONTAMINADO' }
    'ep.realtekNative'       = @{ en = 'Realtek (native)'; pt = 'Realtek (nativo)' }
    'ep.ok'                  = @{ en = 'ok'; pt = 'ok' }
    'ep.noFx'                = @{ en = 'no FX chain'; pt = 'sem cadeia FX' }
    'ep.active'              = @{ en = 'active'; pt = 'ativo' }
    'ep.inactive'            = @{ en = 'inactive({0})'; pt = 'inativo({0})' }
    'ep.stateDisabled'       = @{ en = 'disabled'; pt = 'desativado' }
    'ep.stateNotPresent'     = @{ en = 'not present'; pt = 'ausente' }
    'ep.stateUnplugged'      = @{ en = 'unplugged'; pt = 'desconectado' }
    'ep.noneFound'           = @{ en = '    (no endpoints found)'; pt = '    (nenhum endpoint encontrado)' }
    'ep.fxSfx'               = @{ en = 'SFX (stream)'; pt = 'SFX (stream)' }
    'ep.fxMfx'               = @{ en = 'MFX (mode)'; pt = 'MFX (modo)' }
    'ep.fxSfxOffload'        = @{ en = 'SFX offload'; pt = 'SFX offload' }
    'ep.fxMfxOffload'        = @{ en = 'MFX offload'; pt = 'MFX offload' }

    # ---- selection ----------------------------------------------------------
    'sel.noCandidates'       = @{ en = '  No connected device besides the Realtek ones was found.'; pt = '  Nenhum dispositivo conectado, alem dos da Realtek, foi encontrado.' }
    'sel.hintNumbers'        = @{ en = 'Type the numbers separated by commas (e.g. 1,2)'; pt = 'Digite os numeros separados por virgula (ex: 1,2)' }
    'sel.hintKeys'           = @{ en = 'ENTER = all affected   |   A = all   |   C = cancel'; pt = 'ENTER = todos os afetados   |   T = todos   |   C = cancelar' }
    'sel.choose'             = @{ en = 'Choose'; pt = 'Escolha' }
    'sel.title'              = @{ en = 'Choose the devices'; pt = 'Escolha os dispositivos' }
    'sel.noneAffected'       = @{ en = '  None has the problem now, but you can check any of them.'; pt = '  Nenhum esta com problema agora, mas voce pode marcar qualquer um.' }
    'sel.checkOne'           = @{ en = '  Nothing is checked. Use the SPACE key to check a device, or ESC to go back.'; pt = '  Nada marcado. Use a tecla ESPACO para marcar um dispositivo, ou ESC para voltar.' }
    'sel.hints'              = @{ en = '{0}: move   SPACE: check   A: all   ENTER: continue   ESC: cancel'; pt = '{0}: mover   ESPACO: marcar   T: todos   ENTER: continuar   ESC: cancelar' }

    # ---- backup -------------------------------------------------------------
    'backup.saved'           = @{ en = '    backup: {0}'; pt = '    backup: {0}' }
    'backup.failed'          = @{ en = '    BACKUP FAILED: {0}'; pt = '    FALHA no backup: {0}' }
    'backup.skipDevice'      = @{ en = '    backup failed; skipping this device'; pt = '    backup falhou; pulando este dispositivo' }
    'backup.title'           = @{ en = 'BACKUPS'; pt = 'BACKUPS' }
    'backup.noneYet'         = @{ en = 'No backup has been created yet.'; pt = 'Nenhum backup foi criado ainda.' }
    'backup.expectedPath'    = @{ en = 'Expected location: {0}'; pt = 'Local previsto: {0}' }
    'backup.folderEmpty'     = @{ en = 'The folder exists but is empty.'; pt = 'Pasta existe, mas esta vazia.' }
    'backup.folder'          = @{ en = 'Folder: {0}'; pt = 'Pasta: {0}' }
    'backup.restoreHint'     = @{ en = 'To restore a backup, run as administrator:'; pt = 'Para restaurar um backup, rode como administrador:' }
    'backup.restoreNote'     = @{ en = 'Note: importing restores values but does not remove keys created after the backup. Use "Clean only" for that.'; pt = 'Obs: a importacao restaura valores, mas nao remove chaves criadas depois do backup. Use "So limpar" para isso.' }

    # ---- cleaning -----------------------------------------------------------
    'clean.title'            = @{ en = 'CLEAN ONLY'; pt = 'SO LIMPAR' }
    'clean.intro'            = @{ en = 'Removes the Realtek effects and keeps THX, Dolby and any other effect of the device. Nothing stops them from coming back: for that, use "Fix and protect".'; pt = 'Remove os efeitos da Realtek e mantem THX, Dolby e qualquer outro efeito do dispositivo. Nada impede que eles voltem: para isso, use "Corrigir e proteger".' }
    'clean.confirm'          = @{ en = '  Back up and clean {0} device(s)?'; pt = '  Fazer backup e limpar {0} dispositivo(s)?' }
    'clean.nothingHere'      = @{ en = '    no Realtek entries found on this endpoint'; pt = '    nada de Realtek encontrado neste endpoint' }
    'clean.nothingToDo'      = @{ en = '    nothing to clean (no FX chain)'; pt = '    nada a limpar (sem cadeia FX)' }
    'clean.capxAsk'          = @{ en = '    Also try to remove the CAPX subkey (optional, cosmetic)?'; pt = '    Tentar remover tambem a subchave CAPX (opcional, cosmetico)?' }
    'clean.capxKept'         = @{ en = '    the CAPX subkey could not be removed - this does not matter: the service recreates it on every run and the effects chain stays clean.'; pt = '    a subchave CAPX nao pudo ser removida - isso nao importa: o servico a recria a cada execucao e a cadeia de efeitos continua limpa.' }
    'clean.capxRemoved'      = @{ en = '    CAPX subkey removed'; pt = '    subchave CAPX removida' }
    'clean.warnReturns'      = @{ en = 'Without the protection, the problem comes back the next time the Realtek service runs.'; pt = 'Sem a protecao, o problema volta na proxima vez que o servico da Realtek rodar.' }
    'clean.doneOne'          = @{ en = 'Done! 1 device is clean'; pt = 'Pronto! 1 dispositivo limpo' }
    'clean.doneMany'         = @{ en = 'Done! {0} devices are clean'; pt = 'Pronto! {0} dispositivos limpos' }

    # ---- block --------------------------------------------------------------
    'block.title'            = @{ en = 'FIX AND PROTECT'; pt = 'CORRIGIR E PROTEGER' }
    'block.intro'            = @{ en = 'Makes a backup, removes the Realtek effects and keeps the Realtek service from putting them back. Synapse, THX, Dolby and the built-in audio of the PC keep working as before.'; pt = 'Faz um backup, remove os efeitos da Realtek e impede o servico da Realtek de coloca-los de volta. Synapse, THX, Dolby e o audio do proprio PC continuam funcionando como antes.' }
    'block.howTitle'         = @{ en = 'HOW THE PROTECTION WORKS'; pt = 'COMO A PROTECAO FUNCIONA' }
    'block.how1'             = @{ en = '  1. Windows gives the Realtek service an identity of its own (the "per-service SID" feature, officially supported)'; pt = '  1. O Windows da ao servico Realtek uma identidade propria (recurso "SID por servico", suportado oficialmente)' }
    'block.how2'             = @{ en = '  2. A rule is applied denying write access to that identity alone on the effects key of the chosen device'; pt = '  2. E aplicada uma regra negando escrita APENAS a essa identidade na chave de efeitos do dispositivo escolhido' }
    'block.notTitle'         = @{ en = 'WHAT DOES NOT CHANGE'; pt = 'O QUE NAO MUDA' }
    'block.not1'             = @{ en = '  - Synapse, THX, Dolby and other apps keep configuring normally'; pt = '  - Synapse, THX, Dolby e demais apps continuam configurando normalmente' }
    'block.not2'             = @{ en = '  - Realtek onboard audio keeps all of its effects'; pt = '  - O audio Realtek onboard continua com todos os efeitos' }
    'block.not3'             = @{ en = '  - No driver or service is uninstalled'; pt = '  - Nenhum driver ou servico e desinstalado' }
    'block.confirm'          = @{ en = '  Fix and protect {0} device(s)?'; pt = '  Corrigir e proteger {0} dispositivo(s)?' }
    'block.doneOne'          = @{ en = 'Done! 1 device is protected'; pt = 'Pronto! 1 dispositivo protegido' }
    'block.doneMany'         = @{ en = 'Done! {0} devices are protected'; pt = 'Pronto! {0} dispositivos protegidos' }
    'block.doneAdvice'       = @{ en = 'To confirm, restart the PC and look at "See my devices" again.'; pt = 'Para confirmar, reinicie o PC e olhe "Ver meus dispositivos" de novo.' }
    'result.section'         = @{ en = 'Result'; pt = 'Resultado' }
    'result.failed'          = @{ en = '{0} of {1} device(s) could not be done'; pt = '{0} de {1} dispositivo(s) nao deram certo' }
    'result.failedAdvice'    = @{ en = 'The messages above say why. You can try again.'; pt = 'As mensagens acima dizem o motivo. Voce pode tentar de novo.' }
    'block.serviceMissing'   = @{ en = 'Realtek service not found - nothing to block.'; pt = 'Servico Realtek nao encontrado - nada a bloquear.' }
    'block.stopSection'      = @{ en = 'Stopping the service'; pt = 'Parando o servico' }
    'block.stopped'          = @{ en = '    service stopped'; pt = '    servico parado' }
    'block.alreadyStopped'   = @{ en = '    service was already stopped'; pt = '    servico ja estava parado' }
    'block.sidSection'       = @{ en = 'Enabling the per-service SID'; pt = 'Ativando SID por servico' }
    'block.sidAlready'       = @{ en = '    SID already enabled ({0})'; pt = '    SID ja ativo ({0})' }
    'block.sidEnabled'       = @{ en = '    per-service SID enabled'; pt = '    SID por servico ativado' }
    'block.sidFailed'        = @{ en = '    FAILED to enable the SID: {0}'; pt = '    FALHA ao ativar o SID: {0}' }
    'block.sidAbort'         = @{ en = 'Could not enable the service SID. Aborting.'; pt = 'Nao foi possivel ativar o SID. Abortando.' }
    'block.applySection'     = @{ en = 'Backup, cleanup and block'; pt = 'Backup, limpeza e bloqueio' }
    'block.noFxInherit'      = @{ en = '    FxProperties missing: applying on the endpoint (inherited)'; pt = '    FxProperties ausente: aplicando no endpoint (com heranca)' }
    'block.currentOwner'     = @{ en = '    current owner: {0}'; pt = '    proprietario atual: {0}' }
    'block.applied'          = @{ en = '    block applied to: {0}'; pt = '    bloqueio aplicado em: {0}' }
    'block.errAdmin'         = @{ en = '    Confirm PowerShell was opened as Administrator.'; pt = '    Confirme que o PowerShell foi aberto como Administrador.' }
    'block.errAv'            = @{ en = '    If it persists, security software may be preventing registry permission changes.'; pt = '    Se persistir, algum antivirus/protecao pode estar impedindo alteracoes de permissao no registro.' }
    'block.next1'            = @{ en = 'The Realtek service does not start by itself. If you use its effects on the built-in audio, bring it back with:'; pt = 'O servico da Realtek nao inicia sozinho. Se voce usa os efeitos dele no audio do PC, reative com:' }

    # ---- revert -------------------------------------------------------------
    'revert.title'           = @{ en = 'UNDO THE PROTECTION'; pt = 'DESFAZER A PROTECAO' }
    'revert.none'            = @{ en = 'No protected device was found.'; pt = 'Nenhum dispositivo protegido foi encontrado.' }
    'revert.section'         = @{ en = 'Protected devices'; pt = 'Dispositivos protegidos' }
    'revert.confirm'         = @{ en = 'Remove the protection from all of them?'; pt = 'Remover a protecao de todos eles?' }
    'revert.removed'         = @{ en = '    block removed from: {0}'; pt = '    bloqueio removido de: {0}' }
    'revert.notFoundHere'    = @{ en = '    no block found on this endpoint'; pt = '    nenhum bloqueio encontrado neste endpoint' }
    'revert.ownerRestored'   = @{ en = '    original owner restored'; pt = '    proprietario original restaurado' }
    'revert.ownerFailed'     = @{ en = '    warning: could not restore the original owner'; pt = '    aviso: nao foi possivel restaurar o proprietario' }
    'revert.aclNote'         = @{ en = 'The Administrators write permission added during cleanup is left in place.'; pt = 'A permissao de escrita para Administradores, adicionada na limpeza, permanece.' }
    'revert.sidNote'         = @{ en = 'The per-service SID stays enabled (harmless).'; pt = 'O SID por servico permanece ativo (inofensivo).' }
    'revert.sidDisable'      = @{ en = 'To disable it too:  sc.exe sidtype {0} none'; pt = 'Para desativa-lo:  sc.exe sidtype {0} none' }

    # ---- windows audio ------------------------------------------------------
    'audio.title'            = @{ en = 'RESTART WINDOWS AUDIO'; pt = 'REINICIAR O AUDIO DO WINDOWS' }
    'audio.explain'          = @{ en = 'Reloads the effects chain so registry changes take effect without rebooting the computer.'; pt = 'Recarrega a cadeia de efeitos para que as alteracoes no registro valham sem precisar reiniciar o computador.' }
    'audio.warn'             = @{ en = 'Sound drops out for a few seconds. Applications already playing audio may need to be reopened.'; pt = 'O som cai por alguns segundos. Aplicativos que ja estao tocando audio podem precisar ser reabertos.' }
    'audio.confirm'          = @{ en = 'Restart Windows Audio now?'; pt = 'Reiniciar o Audio do Windows agora?' }
    'audio.offer'            = @{ en = 'Restart Windows Audio now to apply the changes?'; pt = 'Reiniciar o Audio do Windows agora para aplicar as alteracoes?' }
    'audio.restarting'       = @{ en = '    restarting Windows Audio...'; pt = '    reiniciando o Audio do Windows...' }
    'audio.done'             = @{ en = '    Windows Audio restarted'; pt = '    Audio do Windows reiniciado' }
    'audio.failed'           = @{ en = '    could not restart Windows Audio: {0}'; pt = '    nao foi possivel reiniciar o Audio do Windows: {0}' }
    'audio.manualHint'       = @{ en = 'To do it by hand later:'; pt = 'Para fazer manualmente depois:' }

    # ---- service control ----------------------------------------------------
    'svc.title'              = @{ en = 'REALTEK SERVICE'; pt = 'SERVICO DA REALTEK' }
    'svc.notFound'           = @{ en = 'Realtek service not found.'; pt = 'Servico Realtek nao encontrado.' }
    'svc.name'               = @{ en = 'Service : {0}'; pt = 'Servico : {0}' }
    'svc.state'              = @{ en = 'State   : {0}'; pt = 'Estado  : {0}' }
    'svc.startup'            = @{ en = 'Startup : {0}'; pt = 'Inicio  : {0}' }
    'svc.warn1'              = @{ en = 'Disabling the service is the most reliable fix, but you lose the Realtek Audio Console effects on the built-in speakers.'; pt = 'Desativar o servico e a solucao mais garantida, porem voce perde os efeitos do Realtek Audio Console no audio interno do aparelho.' }
    'svc.warn3'              = @{ en = 'Sound playback itself does NOT stop working.'; pt = 'A reproducao de som NAO para de funcionar.' }
    'svc.opt1'               = @{ en = 'Disable'; pt = 'Desativar' }
    'svc.opt1Desc'           = @{ en = 'Stops the service and keeps it from starting again.'; pt = 'Para o servico e impede que ele volte a iniciar.' }
    'svc.opt2'               = @{ en = 'Re-enable'; pt = 'Reativar' }
    'svc.opt2Desc'           = @{ en = 'Makes the service start by itself again, and starts it.'; pt = 'Faz o servico voltar a iniciar sozinho, e o inicia.' }
    'svc.opt3'               = @{ en = 'Just stop it now'; pt = 'So parar agora' }
    'svc.opt3Desc'           = @{ en = 'Stops the service, which still starts again by itself later.'; pt = 'Para o servico, que ainda volta a iniciar sozinho depois.' }
    'svc.doneDisabled'       = @{ en = 'Service stopped and disabled.'; pt = 'Servico parado e desabilitado.' }
    'svc.doneEnabled'        = @{ en = 'Service set to Automatic and started.'; pt = 'Servico em Automatico e iniciado.' }
    'svc.doneStopped'        = @{ en = 'Service stopped.'; pt = 'Servico parado.' }

    # ---- about --------------------------------------------------------------
    'about.title'            = @{ en = 'ABOUT THE PROBLEM'; pt = 'SOBRE O PROBLEMA' }
    'about.sympTitle'        = @{ en = 'SYMPTOMS'; pt = 'SINTOMAS' }
    'about.symp'             = @{ en = '  USB or wireless headset/speakers with fluctuating gain, hiss, crackling, unstable volume, or per-app volume control that stops working. The problem returns after every reboot.'; pt = '  Headset ou caixa de som USB/wireless com ganho oscilando, chiado, estalos, volume instavel ou controle de volume por aplicativo que para de funcionar. O problema volta a cada reinicializacao.' }
    'about.causeTitle'       = @{ en = 'CAUSE'; pt = 'CAUSA' }
    'about.cause'            = @{ en = '  The Realtek audio service walks the Windows audio endpoints and appends its APOs (effects) to the effects chain of devices that are not Realtek. With two audio processors acting on the same stream, the symptoms above appear.'; pt = '  O servico de audio da Realtek percorre os endpoints de audio do Windows e anexa os APOs (efeitos) da Realtek a cadeia de efeitos de dispositivos que nao sao Realtek. Com dois processadores de audio atuando sobre o mesmo fluxo, surgem os sintomas acima.' }
    'about.regNote'          = @{ en = '  The effects chain is stored at:'; pt = '  A cadeia de efeitos fica registrada em:' }
    'about.orderTitle'       = @{ en = 'RECOMMENDED ORDER'; pt = 'ORDEM RECOMENDADA' }
    'about.order1'           = @{ en = '  1) See my devices   - shows whether this is your case'; pt = '  1) Ver meus dispositivos  - mostra se o seu caso e este' }
    'about.order2'           = @{ en = '  2) Fix and protect  - cleans and protects (backs up first)'; pt = '  2) Corrigir e proteger    - limpa e protege (faz backup antes)' }
    'about.order3'           = @{ en = '  3) Restart the PC   - the service runs at startup'; pt = '  3) Reiniciar o PC         - o servico roda na inicializacao' }
    'about.order4'           = @{ en = '  4) See my devices   - confirms the result'; pt = '  4) Ver meus dispositivos  - confirma o resultado' }
    'about.failTitle'        = @{ en = 'IF THE PROTECTION DOES NOT HOLD'; pt = 'SE A PROTECAO NAO SEGURAR' }
    'about.fail'             = @{ en = '  It means whatever writes is not this service, but another component (likely the driver itself, via PnP). The guaranteed alternative is disabling the service (option "Realtek service"), which does not stop built-in audio from working - it only removes the Realtek Audio Console effects.'; pt = '  Significa que quem escreve nao e este servico, e sim outro componente (provavelmente o proprio driver, via PnP). A alternativa garantida e desativar o servico (opcao "Servico da Realtek"), o que nao impede o audio interno de funcionar - apenas remove os efeitos do Realtek Audio Console.' }
    'about.warnTitle'        = @{ en = 'DISCLAIMER'; pt = 'AVISO' }
    'about.warn'             = @{ en = '  This tool changes Windows registry permissions and values. Backups are created automatically, but use at your own risk.'; pt = '  Esta ferramenta altera permissoes e valores do registro do Windows. Backups sao gerados automaticamente, mas use por sua conta e risco.' }

    # ---- registry access ----------------------------------------------------
    'acl.grantNeeded'        = @{ en = '    key is read-only for administrators: taking ownership'; pt = '    chave somente leitura para administradores: assumindo a propriedade' }
    'acl.granted'            = @{ en = '    write access granted'; pt = '    acesso de escrita concedido' }
    'ep.clsidNotRegistered'  = @{ en = '(not registered on this system)'; pt = '(nao registrado neste sistema)' }
    'acl.dumpTitle'          = @{ en = '    current permissions on this key:'; pt = '    permissoes atuais nesta chave:' }
    'acl.dumpUnreadable'     = @{ en = '      (the ACL could not be read)'; pt = '      (nao foi possivel ler a ACL)' }
    'acl.dumpHint'           = @{ en = '    Please report the block above if the cleanup keeps failing.'; pt = '    Reporte o bloco acima se a limpeza continuar falhando.' }
    'acl.grantFailed'        = @{ en = '    could not obtain write access to the effects key'; pt = '    nao foi possivel obter acesso de escrita na chave de efeitos' }

    # ---- privileges ---------------------------------------------------------
    'priv.loadFailed'        = @{ en = '    warning: could not load the privilege helper'; pt = '    aviso: nao foi possivel carregar o auxiliar de privilegios' }
}

# Interface language, decided at startup.
$script:Language = 'en'

function Get-Text {
    <#
        Returns the localized string for a key, optionally formatted.
        Falls back to English and then to the key itself, so a missing entry
        never breaks the script.
    #>
    param(
        [Parameter(Mandatory)][string]$Key,
        [object[]]$FormatArgs
    )

    $entry = $script:Messages[$Key]
    if (-not $entry) { return $Key }

    $text = $entry[$script:Language]
    if (-not $text) { $text = $entry['en'] }
    if (-not $text) { return $Key }

    # @() guards against a single unwrapped value, whose .Count can be $null
    $values = @($FormatArgs)
    if ($null -ne $FormatArgs -and $values.Count -gt 0) {
        try { return ($text -f $values) } catch { return $text }
    }
    return $text
}

# Short alias used throughout the script.
Set-Alias -Name T -Value Get-Text -Scope Script

# ==============================================================================
#  CONFIGURATION
# ==============================================================================

# Shown under the menu banner, so bug reports can say which build they ran.
$script:Version = '1.2.0'

# Backups land on the Desktop; fall back to the user profile, then to TEMP,
# in case the Desktop folder is redirected or unavailable.
$script:BackupRoot = [Environment]::GetFolderPath('Desktop')
if ([string]::IsNullOrWhiteSpace($script:BackupRoot)) {
    $script:BackupRoot = if ($env:USERPROFILE) { Join-Path $env:USERPROFILE 'Desktop' } else { $null }
}
if ([string]::IsNullOrWhiteSpace($script:BackupRoot) -or -not (Test-Path $script:BackupRoot)) {
    $script:BackupRoot = if ($env:USERPROFILE) { $env:USERPROFILE } else { $env:TEMP }
}
$script:BackupFolder = Join-Path $script:BackupRoot 'RealtekAPOFix_Backups'

$script:MMDeviceRoots = @{
    'Render'  = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render'
    'Capture' = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Capture'
}

# Effects-chain property set (FMTID) and the property IDs that matter:
#   ,13 = SFX (stream effects)     ,19 = SFX offload
#   ,14 = MFX (mode effects)       ,20 = MFX offload
$script:FxFmtId = '{d04e05a6-594b-4fb6-a80d-01af5eed7d1d}'

$script:FxPropertyLabels = [ordered]@{
    "$($script:FxFmtId),13" = 'ep.fxSfx'
    "$($script:FxFmtId),14" = 'ep.fxMfx'
    "$($script:FxFmtId),19" = 'ep.fxSfxOffload'
    "$($script:FxFmtId),20" = 'ep.fxMfxOffload'
}

# Endpoint identification properties.
$script:PropDevicePath  = '{b3f8fa53-0004-438e-9003-51a46e139bfc},2'
$script:PropFriendly    = '{a45c254e-df1c-4efd-8020-67d146a850e0},2'
$script:PropDescription = '{b3f8fa53-0004-438e-9003-51a46e139bfc},6'

# CAPX context subkey the Realtek service creates inside an endpoint.
$script:CapxSubKey = '{12325c6d-6d93-4ab3-bff6-d04968d361dd}'

# Pattern identifying a binary or service as belonging to Realtek.
$script:RealtekPattern = 'rtk|realtek'

# Built-in Administrators group.
$script:AdminsSid = 'S-1-5-32-544'

# ==============================================================================
#  CONSOLE HELPERS
# ==============================================================================

# Drawn from character codes so this file stays ASCII.
$script:LineChar = [string][char]0x2500
$script:DotChar  = [string][char]0x25CF
$script:GoodChar = [string][char]0x221A   # the usual check mark and cross are
$script:BadChar  = [string][char]0x00D7   # missing from the classic console fonts
$script:ArrowChar = [string][char]0x25BA
$script:MoveChars = [string][char]0x2191 + [char]0x2193
$script:CornerChars = [string[]][char[]](0x250C, 0x2510, 0x2514, 0x2518, 0x2502)
$script:ToolName = 'Realtek APO Fix'

# Themes change what a color name looks like, so only the ones that can be read in
# every Windows Terminal theme are used: the window's own color for text, and Red,
# DarkGreen, DarkYellow and DarkCyan to stand out. White and Gray vanish in light
# themes. A selected row is Black on White.
$script:TextColor = 'Gray'
try {
    $windowColor = $Host.UI.RawUI.ForegroundColor
    if ([Enum]::IsDefined([ConsoleColor], $windowColor)) { $script:TextColor = "$windowColor" }
} catch { }

# Text wider than this is tiring to read, however large the window is.
$script:MaxTextWidth = 100

function Get-ScreenWidth {
    # Columns that can be used. The last one is left out: writing on it makes some
    # consoles wrap on their own.
    $width = 0
    try { $width = $Host.UI.RawUI.WindowSize.Width - 1 } catch { }
    if ($width -le 0) { return 79 }
    return [Math]::Max(30, $width)
}

function Get-ScreenHeight {
    $height = 0
    try { $height = $Host.UI.RawUI.WindowSize.Height } catch { }
    if ($height -le 0) { return 25 }
    return $height
}

function Split-Text {
    # Breaks a text at spaces into lines of at most $Width characters.
    param([string]$Text, [int]$Width)

    $rest = $Text
    while ($rest.Length -gt $Width) {
        $cut = $rest.LastIndexOf(' ', $Width)
        if ($cut -le 0) { $cut = $rest.IndexOf(' ') }   # one long word, such as a path
        if ($cut -le 0) { break }
        $rest.Substring(0, $cut).TrimEnd()
        $rest = $rest.Substring($cut + 1).TrimStart()
    }
    $rest
}

function Write-Line {
    <#
        Writes a text wrapped to the window. The next lines keep the indentation,
        after the "1." or "-" of a list item. -NoWrap is for commands and paths,
        which must stay in one piece to be copied.
    #>
    param([string]$Text = '', [string]$Color = $script:TextColor, [switch]$NoWrap)

    if ($Text -eq '') { Write-Host ''; return }
    if ($NoWrap)      { Write-Host $Text -ForegroundColor $Color; return }

    $indent = [regex]::Match($Text, '^\s*((\d+[.)]|-|>>)\s+)?').Value
    $width  = [Math]::Min((Get-ScreenWidth), $script:MaxTextWidth) - $indent.Length
    $lines  = @(Split-Text -Text $Text.Substring($indent.Length) -Width $width)
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $prefix = if ($i -eq 0) { $indent } else { ' ' * $indent.Length }
        Write-Host ($prefix + $lines[$i]) -ForegroundColor $Color
    }
}

function Write-Field {
    # A label and its value side by side; the value wraps in its own column.
    param([string]$Label, [string]$Value, [int]$LabelWidth, [string]$LabelColor = $script:TextColor, [string]$ValueColor = $script:TextColor)

    $room = [Math]::Min((Get-ScreenWidth), $script:MaxTextWidth) - $LabelWidth
    if ($room -lt 20 -and $Value.Length -gt $room) {
        # Too narrow for two columns: the value goes below.
        Write-Host $Label.TrimEnd() -ForegroundColor $LabelColor
        Write-Line ('        ' + $Value) $ValueColor
        return
    }
    $lines = @(Split-Text -Text $Value -Width $room)
    Write-Host $Label.PadRight($LabelWidth) -NoNewline -ForegroundColor $LabelColor
    Write-Host $lines[0] -ForegroundColor $ValueColor
    for ($i = 1; $i -lt $lines.Count; $i++) {
        Write-Host ((' ' * $LabelWidth) + $lines[$i]) -ForegroundColor $ValueColor
    }
}

function Write-Rule {
    # A horizontal line up to the edge of the text, after an optional title.
    param([string]$Title, [string]$Color = 'DarkCyan')

    $width = [Math]::Min((Get-ScreenWidth), $script:MaxTextWidth) - 2
    Write-Host '  ' -NoNewline
    if ($Title) {
        Write-Host "$Title " -NoNewline -ForegroundColor $script:TextColor
        $width -= $Title.Length + 1
    }
    Write-Host ($script:LineChar * [Math]::Max(0, $width)) -ForegroundColor $Color
}

function Write-Header {
    param([string]$Text)
    Clear-Host
    Write-Host ''
    Write-Line "  $Text" 'DarkCyan'
    Write-Rule -Color DarkCyan
}

function Write-Section {
    param([string]$Text)
    Write-Host ''
    if ($Text.Length + 6 -lt (Get-ScreenWidth)) { Write-Rule -Title $Text; return }
    Write-Line "  $Text" $script:TextColor
    Write-Rule
}

function Get-TextWidth {
    # Columns a text takes on the screen. Chinese, Japanese and Korean characters
    # take two. So does an emoji, which already counts as two in .NET.
    param([string]$Text)
    $wide = '[\u1100-\u115F\u2E80-\uA4CF\uAC00-\uD7A3\uF900-\uFAFF\uFE30-\uFE6F\uFF00-\uFF60\uFFE0-\uFFE6]'
    return $Text.Length + [regex]::Matches($Text, $wide).Count
}

function Format-Cell {
    # Pads or shortens a text to a fixed number of columns.
    param([string]$Text, [int]$Width)

    if ((Get-TextWidth $Text) -gt $Width) {
        $dots = if ($Width -gt 3) { '...' } else { '' }
        while ((Get-TextWidth $Text) -gt $Width - $dots.Length) { $Text = $Text.Substring(0, $Text.Length - 1) }
        $Text = ($Text -replace '[\uD800-\uDBFF]$', '') + $dots   # never half an emoji
    }
    return $Text + ' ' * ($Width - (Get-TextWidth $Text))
}

function Confirm-Action {
    param([string]$Question, [switch]$DefaultNo)
    $suffix = if ($DefaultNo) { T 'common.yesNo' } else { T 'common.yes' }
    Clear-KeyBuffer
    $answer = Read-Host "$Question $suffix"
    if ([string]::IsNullOrWhiteSpace($answer)) { return (-not $DefaultNo) }
    # accepts S (sim) and Y (yes) so it works in both languages
    return ($answer -match '^[SsYy]')
}

function Test-KeyInput {
    # False where keys cannot be read one by one, such as PowerShell ISE.
    try { [void][Console]::KeyAvailable; return $true } catch { return $false }
}

function Clear-KeyBuffer {
    # Drops the keys pressed while the tool was busy, so that they do not answer
    # a question the user has not seen yet.
    if (-not (Test-KeyInput)) { return }
    while (Test-KeyPressed) { [void][Console]::ReadKey($true) }
}

function Test-KeyPressed {
    return [Console]::KeyAvailable
}

function Get-ScreenSize {
    return "$(Get-ScreenWidth)x$(Get-ScreenHeight)"
}

function Read-Key {
    # Waits for a key. Returns $null when the window size changes, so that the
    # caller can draw the screen again: the height decides how many lines a list
    # takes, so it matters as much as the width.
    $size = Get-ScreenSize
    while (-not (Test-KeyPressed)) {
        Start-Sleep -Milliseconds 40
        if ((Get-ScreenSize) -eq $size) { continue }
        # Wait for the drag to settle instead of drawing at every step.
        do { $size = Get-ScreenSize; Start-Sleep -Milliseconds 120 } while ((Get-ScreenSize) -ne $size)
        return $null
    }
    return [Console]::ReadKey($true)
}

function Get-CursorRow {
    try { return [Console]::CursorTop } catch { return 0 }
}

function Move-CursorUp {
    # Goes back over the lines just written. Returns $false when they have
    # scrolled out of reach.
    param([int]$Lines)
    $top = [Console]::CursorTop - $Lines
    if ($top -lt 0) { return $false }
    [Console]::SetCursorPosition(0, $top)
    return $true
}

function Set-CursorVisible {
    param([bool]$Visible)
    try { [Console]::CursorVisible = $Visible } catch { }
}

function New-Segment {
    # A piece of a line with its own color. The name of a row is the part that
    # is highlighted when the row is the current one.
    param([string]$Text, [string]$Color = $script:TextColor, [switch]$IsName)
    return [pscustomobject]@{ Text = $Text; Color = $Color; IsName = [bool]$IsName }
}

function Write-Segments {
    # Writes one line, cut and padded to the window, so that it can be written
    # again over itself without leaving anything behind.
    param([array]$Segments, [switch]$Current)

    $room = Get-ScreenWidth
    foreach ($segment in $Segments) {
        if ($room -le 0) { break }
        $text = $segment.Text
        if ((Get-TextWidth $text) -gt $room) { $text = Format-Cell $text.TrimEnd() $room }
        if ($Current -and $segment.IsName) {
            Write-Host $text -NoNewline -ForegroundColor Black -BackgroundColor White
        } else {
            Write-Host $text -NoNewline -ForegroundColor $segment.Color
        }
        $room -= Get-TextWidth $text
    }
    Write-Host (' ' * [Math]::Max(0, $room))
}

function Split-Hints {
    # Hints are separated by three spaces. Puts them in as few lines as fit,
    # never splitting one of them.
    param([string]$Text, [int]$Width)

    $line = ''
    foreach ($item in ($Text -split '\s{3,}')) {
        if ($line -and ($line.Length + 3 + $item.Length) -gt $Width) { $line; $line = '' }
        $line = if ($line) { "$line   $item" } else { $item }
    }
    $line
}

function New-ListState {
    # What has to survive a redraw: the current row, the first one on the screen
    # and, in a list with check boxes, which are checked. Above is how many lines
    # of the screen come before the list.
    param([int]$Index = 0, [bool[]]$Checked = @())
    return [pscustomobject]@{ Index = $Index; Top = 0; Checked = $Checked; Above = 0 }
}

function Write-List {
    <#
        Draws the rows, the description of the current one and the key hints, and
        returns how many lines that took. Rows that do not fit the window height
        scroll with the current one.
    #>
    param([array]$Rows, $State, [string]$Hints, [switch]$Multi)

    $width       = [Math]::Min((Get-ScreenWidth), $script:MaxTextWidth)
    $hintLines   = @(Split-Hints -Text $Hints -Width ($width - 2))
    # Always as tall as the longest description, so that nothing below it moves.
    $textHeight  = ($Rows | ForEach-Object { if ($_.Description) { @(Split-Text -Text $_.Description -Width ($width - 4)).Count } else { 0 } } |
                    Measure-Object -Maximum).Maximum
    $rowHeight   = @($Rows[0].Lines).Count
    $extra       = $hintLines.Count + $textHeight + 3
    $room        = (Get-ScreenHeight) - $State.Above - $extra
    $page        = [Math]::Min($Rows.Count, [Math]::Max(3, [Math]::Floor($room / $rowHeight)))
    # In a short window, showing every option matters more than the group titles.
    $headings    = @($Rows | Where-Object { $_.Heading }).Count * 2
    $useHeadings = ($Rows.Count * $rowHeight + $headings) -le $room

    if ($State.Index -lt $State.Top)               { $State.Top = $State.Index }
    if ($State.Index -ge $State.Top + $page)       { $State.Top = $State.Index - $page + 1 }
    if ($State.Top -gt $Rows.Count - $page)        { $State.Top = $Rows.Count - $page }

    $height = 0
    for ($i = $State.Top; $i -lt $State.Top + $page; $i++) {
        $isCurrent = ($i -eq $State.Index)
        $marker    = if ($isCurrent) { "  $($script:ArrowChar) " } else { '    ' }
        $box       = if (-not $Multi) { '' } elseif ($State.Checked[$i]) { '[x] ' } else { '[ ] ' }
        $prefix    = @((New-Segment $marker 'DarkCyan'), (New-Segment $box $script:TextColor))
        if ($useHeadings -and $Rows[$i].Heading) {
            Write-Segments (New-Segment '')
            Write-Segments (New-Segment "  $($Rows[$i].Heading)" $script:TextColor)
            $height += 2
        }
        foreach ($line in $Rows[$i].Lines) {
            Write-Segments -Segments ($prefix + $line.Segments) -Current:$isCurrent
            $prefix = @(New-Segment (' ' * ($marker.Length + $box.Length)))
            $height++
        }
    }
    if ($page -lt $Rows.Count) {
        Write-Segments (New-Segment "    $($State.Top + 1)-$($State.Top + $page) / $($Rows.Count)" $script:TextColor)
        $height++
    }

    Write-Segments (New-Segment '')
    $height++
    if ($textHeight -gt 0) {
        $text = @(Split-Text -Text $Rows[$State.Index].Description -Width ($width - 4))
        for ($i = 0; $i -lt $textHeight; $i++) {
            $line = if ($i -lt $text.Count) { $text[$i] } else { '' }
            Write-Segments (New-Segment "    $line" $script:TextColor)
        }
        Write-Segments (New-Segment '')
        $height += $textHeight + 1
    }
    foreach ($line in $hintLines) {
        Write-Segments (New-Segment "  $line" 'DarkCyan')
        $height++
    }
    return $height
}

function Find-RowIndex {
    param([array]$Rows, [string]$Key)
    for ($i = 0; $i -lt $Rows.Count; $i++) { if ($Rows[$i].Key -eq $Key) { return $i } }
    return -1
}

function Read-List {
    <#
        Lets the user move through the rows with the arrows, or go straight to one
        by its number, and confirm with ENTER. A number never acts by itself.

        Returns Action and Key: 'pick' for ENTER, 'cancel' for ESC, 'other' for a
        typed option that does not exist. Returns $null when the screen has to be
        drawn again; $State keeps the position.
    #>
    param([array]$Rows, $State, [string]$Hints, [switch]$Multi)

    if (-not (Test-KeyInput)) {
        [void](Write-List -Rows $Rows -State $State -Hints $Hints)
        $answer = "$(Read-Host ('  ' + (T 'common.option')))".Trim()
        if ($answer) {
            $index = Find-RowIndex -Rows $Rows -Key $answer
            if ($index -lt 0) { return [pscustomobject]@{ Action = 'other'; Key = $answer } }
            $State.Index = $index
        }
        return [pscustomobject]@{ Action = 'pick'; Key = $Rows[$State.Index].Key }
    }

    $State.Above = Get-CursorRow
    Set-CursorVisible $false
    try {
        while ($true) {
            $height = Write-List -Rows $Rows -State $State -Hints $Hints -Multi:$Multi
            $key    = Read-Key
            if ($null -eq $key) { return $null }

            $typed = "$($key.KeyChar)".ToUpperInvariant()
            $name  = "$($key.Key)"
            if ($name -eq 'Enter')  { return [pscustomobject]@{ Action = 'pick'; Key = $Rows[$State.Index].Key } }
            if ($name -eq 'Escape') { return [pscustomobject]@{ Action = 'cancel'; Key = '' } }

            if     ($name -eq 'UpArrow')   { $State.Index = ($State.Index + $Rows.Count - 1) % $Rows.Count }
            elseif ($name -eq 'DownArrow') { $State.Index = ($State.Index + 1) % $Rows.Count }
            elseif ($name -eq 'Home')      { $State.Index = 0 }
            elseif ($name -eq 'End')       { $State.Index = $Rows.Count - 1 }
            elseif ($Multi) {
                if ($name -eq 'Spacebar') { $State.Checked[$State.Index] = -not $State.Checked[$State.Index] }
                if ($typed -eq 'A' -or $typed -eq 'T') {   # A = all / T = todos
                    $check = ($State.Checked -contains $false)
                    for ($i = 0; $i -lt $Rows.Count; $i++) { $State.Checked[$i] = $check }
                }
                if ($typed -eq 'C') { return [pscustomobject]@{ Action = 'cancel'; Key = '' } }
            }
            elseif ($typed -match '^[0-9A-Z]$') {
                $index = Find-RowIndex -Rows $Rows -Key $typed
                if ($index -ge 0) { $State.Index = $index }
            }

            if (-not (Move-CursorUp $height)) { return $null }
        }
    } finally {
        Set-CursorVisible $true
    }
}

function New-MenuRow {
    # -Heading starts a group: it is written above the row.
    param([string]$Key, [string]$Name, [string]$Description, [string]$Recommended, [string]$Heading)
    $segments = @((New-Segment "$Key " $script:TextColor), (New-Segment " $Name " $script:TextColor -IsName))
    if ($Key -eq $Recommended) { $segments += New-Segment "  $(T 'menu.recommended')" 'DarkGreen' }
    return [pscustomobject]@{ Key = $Key; Description = $Description; Heading = $Heading; Lines = @([pscustomobject]@{ Segments = $segments }) }
}

function Wait-Menu {
    Clear-KeyBuffer
    Write-Host ''
    Write-Host (T 'common.pause') -ForegroundColor $script:TextColor
    [void](Read-Host)
}

function Test-Administrator {
    $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Find-WindowsTerminal {
    <#
        Path of Windows Terminal, or $null when it is missing or should not be
        used. On a standard account the UAC prompt switches to another user, who
        may not have the Terminal app registered, so it is skipped there.
    #>
    $administrators = 'S-1-5-32-544'
    $claims = [Security.Principal.WindowsIdentity]::GetCurrent().Claims
    if (@($claims | Where-Object { $_.Value -eq $administrators }).Count -eq 0) { return $null }

    $terminal = Get-Command wt.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($terminal) { return $terminal.Source }
    return $null
}

function Start-ElevatedProcess {
    <#
        Starts a program as administrator. Returns 'started', 'refused' (the user
        said no to the UAC prompt) or 'failed'.
    #>
    param([string]$FilePath, [string]$Arguments)

    $userRefused = 1223   # ERROR_CANCELLED
    $info = New-Object System.Diagnostics.ProcessStartInfo $FilePath, $Arguments
    $info.UseShellExecute = $true
    $info.Verb = 'runas'

    try {
        [void][System.Diagnostics.Process]::Start($info)
        return 'started'
    } catch {
        $reason = $_.Exception.GetBaseException()
        if ($reason -is [System.ComponentModel.Win32Exception] -and $reason.NativeErrorCode -eq $userRefused) {
            return 'refused'
        }
        Write-Line (T 'common.warning' @($reason.Message)) $script:TextColor
        return 'failed'
    }
}

function Resolve-NetworkPath {
    # Z:\folder\file -> \\server\share\folder\file. Elevated programs do not see the
    # network drives of the user. Any other path is returned as it is.
    param([string]$Path)

    if ($Path -notmatch '^([A-Za-z]):\\') { return $Path }
    $drive = Get-PSDrive -Name $Matches[1] -PSProvider FileSystem -ErrorAction SilentlyContinue
    if ("$($drive.DisplayRoot)" -notlike '\\*') { return $Path }
    # Windows PowerShell may leave a null character at the end of DisplayRoot.
    return $drive.DisplayRoot.TrimEnd([char]0, [char]'\') + $Path.Substring(2)
}

function Start-ElevatedCopy {
    <#
        Reopens this script as administrator in a new window: in Windows Terminal
        when available, otherwise in the classic PowerShell window. The execution
        policy is bypassed for that process only. Returns $false when it did not
        open.
    #>
    param([string]$ScriptPath, [string]$RequestedLanguage)

    $quotedPath = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent((Resolve-NetworkPath $ScriptPath))
    $command    = "& '$quotedPath' -Relaunched"
    if ($RequestedLanguage) { $command += " -Language $RequestedLanguage" }

    # -NoExit with a conditional "exit": the window closes when the tool ends
    # normally, but stays open, showing the error, if it fails or crashes. $? is
    # what tells that the file could not be opened: no exit code is set then.
    $arguments  = "-NoProfile -ExecutionPolicy Bypass -NoExit -Command `"$command; if (`$? -and -not `$LASTEXITCODE) { exit 0 }`""
    $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

    $terminal = Find-WindowsTerminal
    if ($terminal) {
        # Terminal splits its command line at every ";", even inside quotes.
        $terminalArguments = "--title `"Realtek APO Fix`" `"$powershell`" $arguments".Replace(';', '\;')
        $result = Start-ElevatedProcess -FilePath $terminal -Arguments $terminalArguments
        if ($result -ne 'failed') { return ($result -eq 'started') }
    }

    return ((Start-ElevatedProcess -FilePath $powershell -Arguments $arguments) -eq 'started')
}

# ==============================================================================
#  PRIVILEGES AND REGISTRY ACL
#
#  The audio keys are owned by TrustedInstaller. Being an Administrator grants
#  the right to TAKE ownership, but not to change permissions until ownership
#  is actually taken -- and taking it requires enabling SeTakeOwnershipPrivilege
#  in the process token, which PowerShell does not do on its own. That is why a
#  plain Set-Acl fails with "Requested registry access is not allowed" even from
#  an elevated prompt.
# ==============================================================================

$script:PrivilegesReady = $false

function Initialize-Privileges {
    if ($script:PrivilegesReady) { return $true }

    $source = @'
using System;
using System.Runtime.InteropServices;

public class PrivHelper {
    [DllImport("advapi32.dll", SetLastError=true)]
    internal static extern bool OpenProcessToken(IntPtr h, int acc, ref IntPtr phtok);
    [DllImport("advapi32.dll", SetLastError=true)]
    internal static extern bool LookupPrivilegeValue(string host, string name, ref long pluid);
    [DllImport("advapi32.dll", ExactSpelling=true, SetLastError=true)]
    internal static extern bool AdjustTokenPrivileges(IntPtr htok, bool disall,
        ref TokPriv1Luid newst, int len, IntPtr prev, IntPtr relen);
    [DllImport("kernel32.dll", ExactSpelling=true)]
    internal static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
    internal static extern bool CloseHandle(IntPtr hObject);

    [StructLayout(LayoutKind.Sequential, Pack=1)]
    internal struct TokPriv1Luid { public int Count; public long Luid; public int Attr; }

    public static bool Enable(string privilege) {
        IntPtr htok = IntPtr.Zero;
        TokPriv1Luid tp;
        if (!OpenProcessToken(GetCurrentProcess(), 0x20 | 0x8, ref htok)) return false;
        try {
            tp.Count = 1; tp.Luid = 0; tp.Attr = 0x00000002;
            if (!LookupPrivilegeValue(null, privilege, ref tp.Luid)) return false;
            if (!AdjustTokenPrivileges(htok, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero)) return false;
            return Marshal.GetLastWin32Error() == 0;
        } finally { CloseHandle(htok); }
    }
}
'@

    try {
        if (-not ([System.Management.Automation.PSTypeName]'PrivHelper').Type) {
            Add-Type -TypeDefinition $source -Language CSharp -ErrorAction Stop
        }
    } catch {
        Write-Line (T 'priv.loadFailed') 'DarkYellow'
        return $false
    }

    $allEnabled = $true
    foreach ($privilege in @('SeTakeOwnershipPrivilege', 'SeRestorePrivilege',
                             'SeBackupPrivilege', 'SeSecurityPrivilege')) {
        if (-not [PrivHelper]::Enable($privilege)) { $allEnabled = $false }
    }

    $script:PrivilegesReady = $true
    return $allEnabled
}

function ConvertTo-SubKeyPath {
    # "HKLM:\SOFTWARE\..."  ->  "SOFTWARE\..."
    param([string]$PsPath)
    return ($PsPath -replace '^HKLM:\\', '')
}

function Get-KeyOwner {
    param([string]$PsPath)
    try {
        $subKeyPath = ConvertTo-SubKeyPath $PsPath
        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
                   $subKeyPath,
                   [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadSubTree,
                   [System.Security.AccessControl.RegistryRights]::ReadPermissions)
        if (-not $key) { return $null }
        try {
            $acl = $key.GetAccessControl([System.Security.AccessControl.AccessControlSections]::Owner)
            return $acl.GetOwner([System.Security.Principal.SecurityIdentifier]).Value
        } finally { $key.Close() }
    } catch { return $null }
}

function Set-KeyOwner {
    <#
        Takes ownership of a registry key for the Administrators group (or for
        the SID provided). Required before permissions can be modified.
    #>
    param([string]$PsPath, [string]$TargetSid = $script:AdminsSid)

    [void](Initialize-Privileges)

    $subKeyPath = ConvertTo-SubKeyPath $PsPath
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
               $subKeyPath,
               [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
               [System.Security.AccessControl.RegistryRights]::TakeOwnership)
    if (-not $key) { throw 'could not open the key to take ownership' }
    try {
        $acl = $key.GetAccessControl([System.Security.AccessControl.AccessControlSections]::None)
        $acl.SetOwner((New-Object System.Security.Principal.SecurityIdentifier($TargetSid)))
        $key.SetAccessControl($acl)
    } finally { $key.Close() }
}

function Edit-KeyAcl {
    <#
        Opens the key with permission-change rights and runs the supplied script
        block against its ACL object. Takes ownership first when needed.
    #>
    param(
        [string]$PsPath,
        [scriptblock]$Action
    )

    [void](Initialize-Privileges)
    $subKeyPath = ConvertTo-SubKeyPath $PsPath

    $openKey = {
        [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
            $subKeyPath,
            [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
            [System.Security.AccessControl.RegistryRights]::ChangePermissions -bor
            [System.Security.AccessControl.RegistryRights]::ReadPermissions)
    }

    $key = $null
    try { $key = & $openKey } catch { $key = $null }

    if (-not $key) {
        # no WRITE_DAC: take ownership and retry
        Set-KeyOwner -PsPath $PsPath
        $key = & $openKey
    }

    if (-not $key) { throw 'access denied even after taking ownership' }

    try {
        $acl = $key.GetAccessControl([System.Security.AccessControl.AccessControlSections]::Access)
        & $Action $acl
        $key.SetAccessControl($acl)
    } finally { $key.Close() }
}

function Get-KeyAclSafe {
    param([string]$PsPath)
    try {
        $subKeyPath = ConvertTo-SubKeyPath $PsPath
        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
                   $subKeyPath,
                   [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadSubTree,
                   [System.Security.AccessControl.RegistryRights]::ReadPermissions)
        if (-not $key) { return $null }
        try { return $key.GetAccessControl([System.Security.AccessControl.AccessControlSections]::Access) }
        finally { $key.Close() }
    } catch { return $null }
}

function Test-KeyWritable {
    <#
        Can this process write values to the key? The audio endpoint keys are
        owned by TrustedInstaller and frequently grant Administrators read
        access only, so being elevated is not sufficient on its own.
    #>
    param([string]$PsPath)
    try {
        $subKeyPath = ConvertTo-SubKeyPath $PsPath
        # Ask for everything a cleanup needs. Asking for SetValue alone can
        # succeed on a key that still refuses the writes, because a DACL may
        # grant SetValue while denying CreateSubKey, Delete or enumeration.
        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
                   $subKeyPath,
                   [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
                   [System.Security.AccessControl.RegistryRights]::SetValue -bor
                   [System.Security.AccessControl.RegistryRights]::CreateSubKey -bor
                   [System.Security.AccessControl.RegistryRights]::EnumerateSubKeys -bor
                   [System.Security.AccessControl.RegistryRights]::QueryValues -bor
                   [System.Security.AccessControl.RegistryRights]::Delete)
        if (-not $key) { return $false }
        $key.Close()
        return $true
    } catch { return $false }
}

function Set-RegistryMultiString {
    <#
        Writes a REG_MULTI_SZ value through the raw registry API.

        Set-ItemProperty is not used here: the PowerShell registry provider
        opens the key with the whole KEY_WRITE mask, which fails with
        "requested registry access is not allowed" on keys that grant only
        part of it. Opening with exactly the rights needed succeeds where the
        provider does not.
    #>
    param([string]$PsPath, [string]$Name, [string[]]$Values)

    $subKeyPath = ConvertTo-SubKeyPath $PsPath
    $key = $null
    try {
        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
                   $subKeyPath,
                   [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
                   [System.Security.AccessControl.RegistryRights]::SetValue -bor
                   [System.Security.AccessControl.RegistryRights]::QueryValues)
    } catch { $key = $null }

    if (-not $key) { throw 'could not open the key for writing' }

    try {
        $key.SetValue($Name, [string[]]$Values, [Microsoft.Win32.RegistryValueKind]::MultiString)
    } finally { $key.Close() }
}

function Set-KeyFullControlForAdmins {
    <#
        Takes ownership of a key and grants the Administrators group full
        control. Deleting a key needs the DELETE right on the key itself, which
        the narrower grant used for value writes does not reliably provide.
    #>
    param([string]$PsPath)

    try { Set-KeyOwner -PsPath $PsPath } catch { }

    try {
        $adminsSid = $script:AdminsSid
        $fullRule = {
            param($acl)
            $identity = New-Object System.Security.Principal.SecurityIdentifier($adminsSid)
            $acl.AddAccessRule((New-Object System.Security.AccessControl.RegistryAccessRule(
                $identity, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
        }.GetNewClosure()

        Edit-KeyAcl -PsPath $PsPath -Action $fullRule
        return $true
    } catch { return $false }
}

function Grant-TreeFullControl {
    # Applies Set-KeyFullControlForAdmins to a key and everything beneath it.
    param([string]$PsPath)

    [void](Set-KeyFullControlForAdmins -PsPath $PsPath)

    $subKeyPath = ConvertTo-SubKeyPath $PsPath
    $key = $null
    try {
        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
                   $subKeyPath,
                   [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadSubTree,
                   [System.Security.AccessControl.RegistryRights]::EnumerateSubKeys -bor
                   [System.Security.AccessControl.RegistryRights]::QueryValues)
    } catch { $key = $null }

    if (-not $key) { return }

    $children = @()
    try { $children = @($key.GetSubKeyNames()) } catch { } finally { $key.Close() }

    foreach ($child in $children) {
        Grant-TreeFullControl -PsPath (Join-Path $PsPath $child)
    }
}

function Remove-RegistryKeyTreeForced {
    <#
        Deletes a key and everything beneath it.

        Ownership and full control are taken across the whole subtree first,
        because DeleteSubKey needs the DELETE right on each key itself and these
        keys are owned by SYSTEM or TrustedInstaller with children that do not
        necessarily inherit what was granted above them. reg.exe is kept as a
        second attempt: it occasionally succeeds where the .NET call does not.
    #>
    param([string]$ParentPsPath, [string]$Name)

    $childPsPath = Join-Path $ParentPsPath $Name
    if (-not (Test-Path $childPsPath)) { return }

    Grant-TreeFullControl -PsPath $childPsPath

    $dotNetError = $null
    try {
        $parentSubKey = ConvertTo-SubKeyPath $ParentPsPath
        $parent = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
                      $parentSubKey,
                      [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
                      [System.Security.AccessControl.RegistryRights]::EnumerateSubKeys -bor
                      [System.Security.AccessControl.RegistryRights]::QueryValues -bor
                      [System.Security.AccessControl.RegistryRights]::CreateSubKey -bor
                      [System.Security.AccessControl.RegistryRights]::Delete)
        if (-not $parent) { throw 'could not open the parent key' }
        try { $parent.DeleteSubKeyTree($Name, $false) } finally { $parent.Close() }
    } catch {
        $dotNetError = $_.Exception.Message
    }

    if (-not (Test-Path $childPsPath)) { return }

    # second attempt
    $regPath = 'HKLM\' + (ConvertTo-SubKeyPath $childPsPath)
    $output  = & reg.exe delete $regPath /f 2>&1

    if (Test-Path $childPsPath) {
        $detail = if ($dotNetError) { "$dotNetError / $($output -join ' ')" } else { ($output -join ' ') }
        throw $detail
    }
}

function Grant-KeyWriteAccess {
    <#
        Ensures this process can write to the key, taking ownership and adding
        an Allow rule for the Administrators group when it cannot. The original
        owner is recorded first so a revert can restore it.
    #>
    param([string]$PsPath, [switch]$Quiet)

    if (Test-KeyWritable -PsPath $PsPath) { return $true }

    if (-not $Quiet) { Write-Line (T 'acl.grantNeeded') 'DarkYellow' }

    $originalOwner = Get-KeyOwner -PsPath $PsPath
    if ($originalOwner) { Save-OriginalOwner -PsPath $PsPath -Sid $originalOwner }

    try {
        $adminsSid = $script:AdminsSid
        $grantRule = {
            param($acl)
            $identity = New-Object System.Security.Principal.SecurityIdentifier($adminsSid)
            $rule = New-Object System.Security.AccessControl.RegistryAccessRule(
                $identity,
                'SetValue,CreateSubKey,Delete,ReadKey',
                'ContainerInherit,ObjectInherit',
                'None',
                'Allow')
            $acl.AddAccessRule($rule)
        }.GetNewClosure()

        Edit-KeyAcl -PsPath $PsPath -Action $grantRule

        if (Test-KeyWritable -PsPath $PsPath) {
            if (-not $Quiet) { Write-Line (T 'acl.granted') 'DarkGreen' }
            return $true
        }
        if (-not $Quiet) { Write-Line (T 'acl.grantFailed') 'DarkYellow' }
        return $false

    } catch {
        if (-not $Quiet) {
            Write-Line (T 'common.error' @($_.Exception.Message)) 'Red'
            Write-Line (T 'acl.grantFailed') 'DarkYellow'
        }
        return $false
    }
}

function Show-KeyAccessSummary {
    <#
        Prints the owner and access rules of a key. Used when a write fails, so
        the reason is visible in the same run instead of needing another pass.
    #>
    param([string]$PsPath)

    Write-Line (T 'acl.dumpTitle') $script:TextColor

    $owner = Get-KeyOwner -PsPath $PsPath
    if ($owner) {
        try {
            $ownerName = (New-Object System.Security.Principal.SecurityIdentifier($owner)
                         ).Translate([System.Security.Principal.NTAccount]).Value
        } catch { $ownerName = $owner }
        Write-Line ("      owner : {0}" -f $ownerName) $script:TextColor
    }

    $acl = Get-KeyAclSafe -PsPath $PsPath
    if (-not $acl) {
        Write-Line (T 'acl.dumpUnreadable') $script:TextColor
        return
    }

    foreach ($rule in $acl.Access) {
        Write-Line ("      {0,-5} {1,-42} {2}" -f `
                    $rule.AccessControlType, $rule.IdentityReference.Value, $rule.RegistryRights) $script:TextColor
    }
    Write-Line (T 'acl.dumpHint') 'DarkYellow'
}

function Save-OriginalOwner {
    param([string]$PsPath, [string]$Sid)
    if (-not $Sid) { return }
    if (-not (Test-Path $script:BackupFolder)) {
        New-Item -ItemType Directory -Path $script:BackupFolder -Force | Out-Null
    }
    $file = Join-Path $script:BackupFolder 'original_owners.txt'
    $line = "$PsPath|$Sid"
    $existing = @()
    if (Test-Path $file) { $existing = Get-Content $file }
    if ($existing -notcontains $line) { Add-Content -Path $file -Value $line }
}

function Get-SavedOriginalOwner {
    param([string]$PsPath)
    $file = Join-Path $script:BackupFolder 'original_owners.txt'
    if (-not (Test-Path $file)) { return $null }
    foreach ($line in Get-Content $file) {
        $parts = $line -split '\|', 2
        if ($parts[0] -eq $PsPath) { return $parts[1] }
    }
    return $null
}

# ==============================================================================
#  SERVICE DETECTION
# ==============================================================================

function Find-RealtekService {
    <#
        Locates the Realtek audio service without relying on an exact name,
        which varies between driver versions (RtkAudUService,
        RtkAudioUniversalService, ...).
    #>
    $candidates = @()

    try { $services = Get-CimInstance Win32_Service -ErrorAction Stop }
    catch { return $null }

    foreach ($service in $services) {
        $haystack = "$($service.PathName) $($service.Name) $($service.DisplayName)"
        if ($haystack -match $script:RealtekPattern -and $haystack -match 'aud') {
            $candidates += $service
        }
    }

    if ($candidates.Count -eq 0) { return $null }

    $preferred = $candidates | Where-Object { $_.PathName -match 'RtkAudUService' } | Select-Object -First 1
    if ($preferred) { return $preferred }

    return ($candidates | Select-Object -First 1)
}

# ==============================================================================
#  CLSID OWNERSHIP
# ==============================================================================

$script:ClsidCache = @{}
$script:ClsidDllCache = @{}

function Get-ClsidDll {
    # DLL behind a CLSID, as recorded by Get-ClsidOwner; $null when unregistered.
    param([string]$Clsid)
    if ([string]::IsNullOrWhiteSpace($Clsid)) { return $null }
    $key = $Clsid.Trim()
    if ($script:ClsidDllCache.ContainsKey($key)) { return $script:ClsidDllCache[$key] }
    return $null
}

function Get-ClsidOwner {
    <#
        Determines who owns an APO CLSID by looking up the DLL it registers.
        This avoids depending on a hard-coded GUID list, which changes with
        driver versions and differs between machines.

        Returns: 'Realtek', 'THX', 'Dolby', ... or 'Unknown'
    #>
    param([string]$Clsid)

    if ([string]::IsNullOrWhiteSpace($Clsid)) { return 'Unknown' }
    $Clsid = $Clsid.Trim()
    if ($script:ClsidCache.ContainsKey($Clsid)) { return $script:ClsidCache[$Clsid] }

    $owner = 'Unknown'
    $dllPath = $null

    # Packaged COM (MSIX/Store apps) does not register under HKCR\CLSID at all;
    # it lives in the PackagedCom catalog, keyed by CLSID, naming the package.
    # THX Spatial Audio ships this way, which is why it resolved as Unknown.
    $packagedRoot = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PackagedCom\ClassIndex'
    $packagedKey  = Join-Path $packagedRoot $Clsid
    if (Test-Path $packagedKey) {
        try {
            $entry  = Get-Item -Path $packagedKey -ErrorAction Stop
            $names  = @()
            $names += @($entry.GetValueNames() | Where-Object { $_ })
            $names += @($entry.GetSubKeyNames())
            foreach ($name in $names) {
                $value = $null
                try { $value = $entry.GetValue($name) } catch { }
                $candidate = if ($value) { "$name $value" } else { $name }
                if ($candidate) { $dllPath = $candidate; break }
            }
        } catch { $dllPath = $null }
    }

    foreach ($root in @('HKLM:\SOFTWARE\Classes\CLSID',
                        'HKLM:\SOFTWARE\Classes\WOW6432Node\CLSID')) {
        if ($dllPath) { break }
        $path = Join-Path $root "$Clsid\InprocServer32"
        if (Test-Path $path) {
            # The default (unnamed) value is read through the RegistryKey API:
            # Get-ItemProperty exposes it as '(default)' only in some cases and
            # returns nothing in others, which made vendors show as Unknown.
            try {
                $clsidKey = Get-Item -Path $path -ErrorAction Stop
                $dllPath  = $clsidKey.GetValue('')
            } catch { $dllPath = $null }

            if (-not $dllPath) {
                try { $dllPath = (Get-ItemProperty -Path $path -ErrorAction Stop).'(default)' }
                catch { $dllPath = $null }
            }
            if ($dllPath) { break }
        }
    }

    # APO catalog written by RegisterAPO. It carries a FriendlyName and a
    # Copyright even when the COM server is registered somewhere else.
    if (-not $dllPath) {
        $apoKey = Join-Path 'HKLM:\SOFTWARE\Classes\AudioEngine\AudioProcessingObjects' $Clsid
        if (Test-Path $apoKey) {
            try {
                $apo = Get-ItemProperty -Path $apoKey -ErrorAction Stop
                if ($apo.FriendlyName)   { $dllPath = [string]$apo.FriendlyName }
                elseif ($apo.Copyright)  { $dllPath = [string]$apo.Copyright }
            } catch { }
        }
    }

    # Last resort: the CLSID's friendly name, e.g. "RtkAPOEFX2 Class".
    if (-not $dllPath) {
        foreach ($root in @('HKLM:\SOFTWARE\Classes\CLSID',
                            'HKLM:\SOFTWARE\Classes\WOW6432Node\CLSID')) {
            $namePath = Join-Path $root $Clsid
            if (Test-Path $namePath) {
                try {
                    $nameKey  = Get-Item -Path $namePath -ErrorAction Stop
                    $friendly = $nameKey.GetValue('')
                    if ($friendly) { $dllPath = $friendly; break }
                } catch { }
            }
        }
    }

    if ($dllPath) {
        switch -Regex ($dllPath) {
            'rtk|realtek'     { $owner = 'Realtek'     ; break }
            'thx'             { $owner = 'THX'         ; break }
            'dolby|dax'       { $owner = 'Dolby'       ; break }
            'nahimic'         { $owner = 'Nahimic'     ; break }
            'sonic|creative'  { $owner = 'Creative'    ; break }
            'waves|maxxaudio' { $owner = 'Waves'       ; break }
            'razer'           { $owner = 'Razer'       ; break }
            'sennheiser'      { $owner = 'Sennheiser'  ; break }
            'steelseries'     { $owner = 'SteelSeries' ; break }
            'logi'            { $owner = 'Logitech'    ; break }
            default           { $owner = 'Other' }
        }
    }

    $script:ClsidCache[$Clsid]    = $owner
    $script:ClsidDllCache[$Clsid] = $dllPath
    return $owner
}

function Get-ClsidList {
    param($Value)
    if ($null -eq $Value) { return @() }
    if ($Value -is [string]) { return @($Value) }
    return @($Value | Where-Object { $_ -and $_.Trim() -ne '' })
}

# ==============================================================================
#  ENDPOINT ENUMERATION
# ==============================================================================

function Get-AudioEndpoints {
    <#
        Lists every audio endpoint with its friendly name, state and the status
        of its effects chain (clean or contaminated by Realtek).
    #>
    $result = @()

    foreach ($kind in $script:MMDeviceRoots.Keys) {
        $root = $script:MMDeviceRoots[$kind]
        if (-not (Test-Path $root)) { continue }

        foreach ($endpointKey in (Get-ChildItem $root -ErrorAction SilentlyContinue)) {
            $guid          = $endpointKey.PSChildName
            $propertiesKey = Join-Path $endpointKey.PSPath 'Properties'
            $properties    = if (Test-Path $propertiesKey) {
                                 Get-ItemProperty -Path $propertiesKey -ErrorAction SilentlyContinue
                             } else { $null }

            $name = $null
            if ($properties) {
                $name = $properties.$($script:PropFriendly)
                if (-not $name) { $name = $properties.$($script:PropDescription) }
            }
            if (-not $name) { $name = '(unnamed)' }

            $devicePath = if ($properties) { $properties.$($script:PropDevicePath) } else { $null }
            $deviceName = if ($properties) { $properties.$($script:PropDescription) } else { $null }
            $state      = (Get-ItemProperty -Path $endpointKey.PSPath -ErrorAction SilentlyContinue).DeviceState

            $regPath = "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\$kind\$guid"
            $psPath  = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\$kind\$guid"
            $fxPath  = "$psPath\FxProperties"

            $chain      = [ordered]@{}
            $hasRealtek = $false

            if (Test-Path $fxPath) {
                $fx = Get-ItemProperty -Path $fxPath -ErrorAction SilentlyContinue
                foreach ($property in $script:FxPropertyLabels.Keys) {
                    # @() is essential: a single-element array returned from a
                    # function is unwrapped on assignment, and indexing the
                    # resulting string yields characters rather than CLSIDs.
                    $clsids = @(Get-ClsidList $fx.$property)
                    $owners = @()
                    foreach ($clsid in $clsids) {
                        $owner = Get-ClsidOwner $clsid
                        $owners += $owner
                        if ($owner -eq 'Realtek') { $hasRealtek = $true }
                    }
                    $chain[$property] = [pscustomobject]@{
                        LabelKey = $script:FxPropertyLabels[$property]
                        Clsids   = @($clsids)
                        Owners   = @($owners)
                    }
                }
            }

            # Is this an actual Realtek device? VEN_10EC is Realtek's vendor ID.
            $isRealtekNative = ($devicePath -match 'VEN_10EC' -or $devicePath -match 'HDAUDIO.*10EC')

            $result += [pscustomobject]@{
                Kind            = $kind
                Guid            = $guid
                Name            = $name
                DevicePath      = $devicePath
                DeviceName      = $deviceName
                State           = $state
                IsActive        = ($state -eq 1)
                RegPath         = $regPath
                PsPath          = $psPath
                FxPath          = $fxPath
                HasFx           = (Test-Path $fxPath)
                Chain           = $chain
                HasRealtek      = $hasRealtek
                IsRealtekNative = $isRealtekNative
                IsContaminated  = ($hasRealtek -and -not $isRealtekNative)
            }
        }
    }

    return $result
}

function Get-DeviceHint {
    <#
        Identifies the device behind an endpoint, as "bus - device name", so
        endpoints sharing a friendly name (several "Microphone" or "Headset"
        entries, for instance) can be told apart before the user acts on them.
    #>
    param($Endpoint)

    $parts = @(@((Get-DeviceBus -Endpoint $Endpoint), $Endpoint.DeviceName) | Where-Object { $_ })
    return ($parts -join ' - ')
}

function Get-DeviceBus {
    <#
        Extracts the bus and vendor of an endpoint from its device path.
    #>
    param($Endpoint)

    $devicePath = $Endpoint.DevicePath
    if (-not $devicePath) { return '' }

    # USB devices: vendor and product ID
    $match = [regex]::Match($devicePath, 'VID_([0-9A-Fa-f]{4})&PID_([0-9A-Fa-f]{4})')
    if ($match.Success) {
        $vid = $match.Groups[1].Value.ToUpper()
        $vendor = switch ($vid) {
            '1532' { 'Razer' }
            '046D' { 'Logitech' }
            '0B05' { 'ASUS' }
            '1038' { 'SteelSeries' }
            '045E' { 'Microsoft' }
            '0D8C' { 'C-Media' }
            '1B1C' { 'Corsair' }
            '1395' { 'Sennheiser' }
            '0951' { 'HyperX' }
            default { "VID_$vid" }
        }
        return "USB $vendor $($match.Groups[2].Value.ToUpper())"
    }

    # HD Audio devices: codec vendor
    $match = [regex]::Match($devicePath, 'VEN_([0-9A-Fa-f]{4})')
    if ($match.Success) {
        $ven = $match.Groups[1].Value.ToUpper()
        $vendor = switch ($ven) {
            '10EC' { 'Realtek' }
            '10DE' { 'NVIDIA' }
            '1002' { 'AMD' }
            '8086' { 'Intel' }
            default { "VEN_$ven" }
        }
        return "HDAudio $vendor"
    }

    # Bluetooth enumerators vary by profile: BTHENUM, BTHHFENUM (hands-free), ...
    if ($devicePath -match '\bBTH\w*\\|Bluetooth') { return 'Bluetooth' }
    if ($devicePath -match 'SWD\\MMDEVAPI')        { return 'virtual' }

    return ''
}

function Get-EndpointStateText {
    <#
        Human-readable endpoint state. DeviceState is a bit field
        (1 active, 2 disabled, 4 not present, 8 unplugged); the low nibble is
        what matters here.
    #>
    param($Endpoint)

    if ($Endpoint.IsActive) { return T 'ep.active' }

    $code = 0
    try { $code = ([int64]$Endpoint.State) -band 0xF } catch { }

    switch ($code) {
        2 { return T 'ep.stateDisabled' }
        4 { return T 'ep.stateNotPresent' }
        8 { return T 'ep.stateUnplugged' }
        default { return T 'ep.inactive' @($Endpoint.State) }
    }
}

function Get-DirectionText {
    param($Endpoint)
    if ($Endpoint.Kind -eq 'Render') { return T 'ep.output' }
    return T 'ep.input'
}

function Get-EndpointTitle {
    # One endpoint in everyday words, such as "Headset (output) - Galaxy Watch7".
    param($Endpoint)
    $title = "$($Endpoint.Name) ($(Get-DirectionText -Endpoint $Endpoint))"
    if ($Endpoint.DeviceName) { $title += " - $($Endpoint.DeviceName)" }
    return $title
}

function Get-EndpointStatus {
    param($Endpoint, [bool]$Blocked)
    $key, $color = if ($Endpoint.IsContaminated -and $Blocked) { 'ep.affectedBlocked', 'DarkYellow' }
                   elseif ($Endpoint.IsContaminated)           { 'ep.affected', 'Red' }
                   elseif ($Endpoint.IsRealtekNative)          { 'ep.isRealtek', $script:TextColor }
                   elseif ($Blocked)                           { 'ep.protected', 'DarkGreen' }
                   else                                        { 'ep.ok', $script:TextColor }
    $icon = if ($Endpoint.IsContaminated) { "$($script:BadChar) " } elseif ($color -eq 'DarkGreen') { "$($script:GoodChar) " } else { '' }
    return [pscustomobject]@{ Text = $icon + (T $key); Color = $color }
}

function Get-TableLayout {
    <#
        Column widths that fit the content and the window. When they do not fit,
        the device column shrinks, then the name. Returns $null when there is not
        enough room for a table at all.
    #>
    param([array]$Rows, [int]$Room)

    $minimumName   = 14
    $minimumDevice = 24   # shorter than this, a device cannot be recognised
    $widest  = { param($Column) ($Rows | ForEach-Object { Get-TextWidth "$($_.$Column)" } | Measure-Object -Maximum).Maximum }
    $kind    = & $widest 'Kind'
    $name    = & $widest 'Name'
    $device  = & $widest 'Device'
    $gaps    = 6   # two spaces between each of the four columns
    $excess  = $kind + $name + $device + (& $widest 'Status') + $gaps - $Room

    if ($excess -gt 0) {
        $cut = [Math]::Min($excess, [Math]::Max(0, $device - $minimumDevice)); $device -= $cut; $excess -= $cut
        $cut = [Math]::Min($excess, [Math]::Max(0, $name - $minimumName));   $name   -= $cut; $excess -= $cut
    }
    if ($excess -gt 0) { return $null }
    return [pscustomobject]@{ Kind = $kind; Name = $name; Device = $device }
}

function Get-EndpointRows {
    # What the lists show of each endpoint, in everyday words. Without a service
    # name, blocks are not looked up.
    param([array]$Endpoints, [string]$ServiceName)

    foreach ($endpoint in $Endpoints) {
        $blocked = [bool]($ServiceName -and (Get-BlockStatus -Endpoint $endpoint -ServiceName $ServiceName))
        $status  = Get-EndpointStatus -Endpoint $endpoint -Blocked $blocked
        $state   = if ($endpoint.IsActive) { '' } else { " [$(Get-EndpointStateText -Endpoint $endpoint)]" }
        [pscustomobject]@{
            Kind   = Get-DirectionText -Endpoint $endpoint
            Name   = $endpoint.Name
            Device = if ($endpoint.DeviceName) { $endpoint.DeviceName } else { "$(Get-DeviceBus -Endpoint $endpoint)" }
            Status = $status.Text + $state
            Color  = $status.Color
        }
    }
}

function Get-EndpointHeader {
    return [pscustomobject]@{
        Kind = (T 'ep.colKind'); Name = (T 'ep.colName'); Device = (T 'ep.colDevice'); Status = (T 'ep.colStatus'); Color = 'DarkCyan'
    }
}

function Get-EndpointLines {
    # One row as a table line or, without a layout, as a block of three lines.
    param($Row, $Layout, [switch]$IsHeader)

    $colors = if ($IsHeader) { @('DarkCyan') * 3 } else { @($script:TextColor) * 3 }
    if ($Layout) {
        return [pscustomobject]@{ Segments = @(
            (New-Segment ($Row.Kind.PadRight($Layout.Kind) + '  ') $colors[0])
            (New-Segment (Format-Cell $Row.Name $Layout.Name) $colors[1] -IsName)
            (New-Segment ('  ' + (Format-Cell $Row.Device $Layout.Device) + '  ') $colors[2])
            (New-Segment $Row.Status $Row.Color)
        ) }
    }
    [pscustomobject]@{ Segments = @(New-Segment "$($Row.Name) ($($Row.Kind))" $colors[1] -IsName) }
    [pscustomobject]@{ Segments = @(New-Segment "  $($Row.Device)" $colors[2]) }
    [pscustomobject]@{ Segments = @(New-Segment "  $($Row.Status)" $Row.Color) }
}

function Show-EndpointTable {
    <#
        The endpoints in everyday words: a table, or a few lines each in a narrow
        window. -Numbered adds the numbers to pick from, where keys cannot be read.
    #>
    param([array]$Endpoints, [string]$ServiceName, [switch]$Numbered)

    if ($Endpoints.Count -eq 0) { Write-Line (T 'ep.noneFound') $script:TextColor; return }

    $rows   = @(Get-EndpointRows -Endpoints $Endpoints -ServiceName $ServiceName)
    $header = Get-EndpointHeader
    $indent = if ($Numbered) { 2 + "[$($rows.Count)] ".Length } else { 2 }
    $layout = Get-TableLayout -Rows (@($header) + $rows) -Room ((Get-ScreenWidth) - $indent)
    $blank  = New-Segment (' ' * $indent)

    if ($layout) { Write-Segments (@($blank) + (Get-EndpointLines -Row $header -Layout $layout -IsHeader).Segments) }
    for ($i = 0; $i -lt $rows.Count; $i++) {
        $prefix = if ($Numbered) { New-Segment "  [$($i + 1)]".PadRight($indent) $script:TextColor } else { $blank }
        foreach ($line in @(Get-EndpointLines -Row $rows[$i] -Layout $layout)) {
            Write-Segments (@($prefix) + $line.Segments)
            $prefix = $blank
        }
        if (-not $layout -and $i -lt $rows.Count - 1) { Write-Host '' }
    }
}

function Show-Endpoints {
    # The technical listing, with the names Windows uses. Meant for bug reports.
    param([array]$Endpoints)

    foreach ($endpoint in $Endpoints) {
        $label = if ($endpoint.IsContaminated)      { T 'ep.contaminated' }
                 elseif ($endpoint.IsRealtekNative) { T 'ep.realtekNative' }
                 elseif ($endpoint.HasFx)           { T 'ep.ok' }
                 else                               { T 'ep.noFx' }

        Write-Line ("    {0,-8} {1} [{2}] {3} | {4}" -f $endpoint.Kind, $endpoint.Name,
                    (Get-EndpointStateText -Endpoint $endpoint), $label, (Get-DeviceHint -Endpoint $endpoint)) $script:TextColor
    }
}

function Show-ChainDetail {
    param($Endpoint)

    if (-not $Endpoint.HasFx) {
        Write-Line (T 'diag.noFxChain') $script:TextColor
        return
    }

    foreach ($property in $Endpoint.Chain.Keys) {
        $item  = $Endpoint.Chain[$property]
        $label = T $item.LabelKey

        if ($item.Clsids.Count -eq 0) {
            Write-Line ("    {0,-12} : {1}" -f $label, (T 'common.empty')) $script:TextColor
            continue
        }

        $text  = ($item.Owners -join ' + ')
        $color = if ($item.Owners -contains 'Realtek') { 'Red' } else { 'DarkGreen' }
        Write-Field -Label ("    {0,-12} : " -f $label) -Value $text -LabelWidth 19 -LabelColor $script:TextColor -ValueColor $color

        # One line per CLSID with the DLL behind it. This is what makes a bug
        # report useful, and it names the effects the vendor map does not know.
        for ($i = 0; $i -lt $item.Clsids.Count; $i++) {
            $dll = Get-ClsidDll -Clsid $item.Clsids[$i]
            $shown = if (-not $dll)        { T 'ep.clsidNotRegistered' }
                     elseif ($dll -match '\\') { ($dll -split '\\')[-1] }
                     else                    { $dll }
            Write-Line ("      {0}  {1,-12} {2}" -f $item.Clsids[$i], $item.Owners[$i], $shown) $script:TextColor
        }
    }
}

# ==============================================================================
#  BACKUP
# ==============================================================================

function Backup-Endpoint {
    param($Endpoint)

    if (-not (Test-Path $script:BackupFolder)) {
        New-Item -ItemType Directory -Path $script:BackupFolder -Force | Out-Null
    }

    $stamp    = Get-Date -Format 'yyyyMMdd_HHmmss'
    $safeName = ($Endpoint.Name -replace '[^\w\-]', '_')
    $file     = Join-Path $script:BackupFolder "$($Endpoint.Kind)_${safeName}_$stamp.reg"

    $output = & reg.exe export $Endpoint.RegPath $file /y 2>&1
    if ($LASTEXITCODE -eq 0) {
        Write-Line (T 'backup.saved' @($file)) 'DarkGreen' -NoWrap
        return $true
    }
    Write-Line (T 'backup.failed' @($output)) 'Red'
    return $false
}

# ==============================================================================
#  CLEANUP
# ==============================================================================

function Invoke-EndpointCleanup {
    <#
        Removes only the Realtek-owned CLSIDs from the effects chain, keeping
        THX / Dolby / etc. Properties are emptied rather than deleted, which
        keeps the value present for the audio stack.
    #>
    param($Endpoint)

    if (-not $Endpoint.HasFx) {
        Write-Line (T 'clean.nothingToDo') $script:TextColor
        return $false
    }

    # Administrators usually hold read-only rights on these keys, so write
    # access is obtained first. This is advisory: if it cannot be granted the
    # writes are still attempted, and any failure is reported per property.
    [void](Grant-KeyWriteAccess -PsPath $Endpoint.FxPath)

    $changed = $false
    $failed  = $false

    foreach ($property in $Endpoint.Chain.Keys) {
        $item  = $Endpoint.Chain[$property]
        $label = T $item.LabelKey
        if ($item.Clsids.Count -eq 0) { continue }

        $kept = @()
        for ($i = 0; $i -lt $item.Clsids.Count; $i++) {
            if ($item.Owners[$i] -ne 'Realtek') { $kept += $item.Clsids[$i] }
        }

        # nothing from Realtek in this property
        if ($kept.Count -eq $item.Clsids.Count) { continue }

        try {
            Set-RegistryMultiString -PsPath $Endpoint.FxPath -Name $property `
                                    -Values ([string[]]$kept)

            $before = ($item.Owners -join '+')
            $after  = if ($kept.Count -eq 0) { T 'common.empty' }
                      else { (($item.Owners | Where-Object { $_ -ne 'Realtek' }) -join '+') }

            Write-Line ("    {0,-12} : {1}  ->  {2}" -f $label, $before, $after) 'DarkGreen'
            $changed = $true
        } catch {
            Write-Line (T 'common.error' @("$label - $($_.Exception.Message)")) 'Red'
            $failed = $true
        }
    }

    # Show why, so a failure is diagnosable from a single run.
    if ($failed) { Show-KeyAccessSummary -PsPath $Endpoint.FxPath }

    # CAPX subkey created by the service
    $capxPath = Join-Path $Endpoint.FxPath $script:CapxSubKey
    if (Test-Path $capxPath) {
        if (Confirm-Action (T 'clean.capxAsk') -DefaultNo) {
            try {
                Remove-RegistryKeyTreeForced -ParentPsPath $Endpoint.FxPath -Name $script:CapxSubKey
                Write-Line (T 'clean.capxRemoved') 'DarkGreen'
                $changed = $true
            } catch {
                # Not an error worth alarming anyone about: the key holds only
                # metadata, the service recreates it regardless, and the block
                # is what keeps the effects chain clean.
                Write-Line (T 'clean.capxKept') 'DarkYellow'
            }
        }
    }

    if (-not $changed) { Write-Line (T 'clean.nothingHere') $script:TextColor }
    return $changed
}

# ==============================================================================
#  SERVICE SID AND BLOCKING
# ==============================================================================

function Enable-ServiceSid {
    param([string]$ServiceName)

    $current = (& sc.exe qsidtype $ServiceName 2>&1) -join ' '
    if ($current -match 'UNRESTRICTED|RESTRICTED') {
        Write-Line (T 'block.sidAlready' @(($current -replace '\s+', ' ').Trim())) 'DarkGreen'
        return $true
    }

    $output = & sc.exe sidtype $ServiceName unrestricted 2>&1
    if ($LASTEXITCODE -eq 0) {
        Write-Line (T 'block.sidEnabled') 'DarkGreen'
        return $true
    }
    Write-Line (T 'block.sidFailed' @($output)) 'Red'
    return $false
}

function Set-EndpointBlock {
    param($Endpoint, [string]$ServiceName)

    # If FxProperties does not exist yet, protect the endpoint itself with
    # inheritance so the rule applies once the subkey is created.
    $target = if ($Endpoint.HasFx) { $Endpoint.FxPath } else { $Endpoint.PsPath }
    if (-not $Endpoint.HasFx) { Write-Line (T 'block.noFxInherit') 'DarkYellow' }

    # Record the original owner so it can be restored on revert.
    $originalOwner = Get-KeyOwner -PsPath $target
    if ($originalOwner) {
        Save-OriginalOwner -PsPath $target -Sid $originalOwner
        try {
            $ownerName = (New-Object System.Security.Principal.SecurityIdentifier($originalOwner)
                         ).Translate([System.Security.Principal.NTAccount]).Value
        } catch { $ownerName = $originalOwner }
        Write-Line (T 'block.currentOwner' @($ownerName)) $script:TextColor
    }

    try {
        $serviceName = $ServiceName
        $applyRule = {
            param($acl)

            # drop any previous Deny for the same service to avoid duplicates
            $previous = @($acl.Access | Where-Object {
                $_.IdentityReference.Value -like "*$serviceName*" -and
                $_.AccessControlType -eq 'Deny'
            })
            foreach ($rule in $previous) { [void]$acl.RemoveAccessRule($rule) }

            $denyRule = New-Object System.Security.AccessControl.RegistryAccessRule(
                "NT SERVICE\$serviceName",
                'SetValue,CreateSubKey,Delete',
                'ContainerInherit,ObjectInherit',
                'None',
                'Deny')
            $acl.AddAccessRule($denyRule)
        }.GetNewClosure()

        Edit-KeyAcl -PsPath $target -Action $applyRule

        Write-Line (T 'block.applied' @($target)) 'DarkGreen'
        return $true

    } catch {
        Write-Line (T 'common.error' @($_.Exception.Message)) 'Red'
        Write-Line (T 'block.errAdmin') 'DarkYellow'
        Write-Line (T 'block.errAv') 'DarkYellow'
        return $false
    }
}

function Remove-EndpointBlock {
    param($Endpoint, [string]$ServiceName, [switch]$RestoreOwner)

    $removed = $false

    foreach ($target in @($Endpoint.FxPath, $Endpoint.PsPath)) {
        if (-not (Test-Path $target)) { continue }

        $acl = Get-KeyAclSafe -PsPath $target
        if (-not $acl) { continue }

        $existing = @($acl.Access | Where-Object {
            $_.IdentityReference.Value -like "*$ServiceName*" -and $_.AccessControlType -eq 'Deny'
        })
        if ($existing.Count -eq 0) { continue }

        try {
            $serviceName = $ServiceName
            $removeRule = {
                param($currentAcl)
                $rules = @($currentAcl.Access | Where-Object {
                    $_.IdentityReference.Value -like "*$serviceName*" -and
                    $_.AccessControlType -eq 'Deny'
                })
                foreach ($rule in $rules) { [void]$currentAcl.RemoveAccessRule($rule) }
            }.GetNewClosure()

            Edit-KeyAcl -PsPath $target -Action $removeRule

            Write-Line (T 'revert.removed' @($target)) 'DarkGreen'
            $removed = $true

            if ($RestoreOwner) {
                $originalSid = Get-SavedOriginalOwner -PsPath $target
                if ($originalSid) {
                    try {
                        Set-KeyOwner -PsPath $target -TargetSid $originalSid
                        Write-Line (T 'revert.ownerRestored') 'DarkGreen'
                    } catch {
                        Write-Line (T 'revert.ownerFailed') 'DarkYellow'
                    }
                }
            }
        } catch {
            Write-Line (T 'common.error' @($_.Exception.Message)) 'Red'
        }
    }

    if (-not $removed) { Write-Line (T 'revert.notFoundHere') $script:TextColor }
    return $removed
}

function Get-BlockStatus {
    param($Endpoint, [string]$ServiceName)

    foreach ($target in @($Endpoint.FxPath, $Endpoint.PsPath)) {
        if (-not (Test-Path $target)) { continue }
        $acl = Get-KeyAclSafe -PsPath $target
        if (-not $acl) { continue }
        $found = @($acl.Access | Where-Object {
            $_.IdentityReference.Value -like "*$ServiceName*" -and $_.AccessControlType -eq 'Deny'
        })
        if ($found.Count -gt 0) { return $true }
    }
    return $false
}

# ==============================================================================
#  SELECTION
# ==============================================================================

function Read-EndpointNumbers {
    # The numbers of the endpoints, typed. Only where keys cannot be read.
    param([array]$Candidates, [string]$ServiceName)

    Show-EndpointTable -Endpoints $Candidates -ServiceName $ServiceName -Numbered
    Write-Line ''
    Write-Line (T 'sel.hintNumbers') $script:TextColor
    Write-Line (T 'sel.hintKeys') $script:TextColor
    $answer = Read-Host (T 'sel.choose')

    if ($answer -match '^[Cc]')   { return @() }
    if ($answer -match '^[AaTt]') { return $Candidates }   # A = all / T = todos
    if ([string]::IsNullOrWhiteSpace($answer)) { return @($Candidates | Where-Object { $_.IsContaminated }) }

    $selected = @()
    foreach ($token in ($answer -split ',')) {
        $token = $token.Trim()
        if ($token -match '^\d+$') {
            $index = [int]$token - 1
            if ($index -ge 0 -and $index -lt $Candidates.Count) { $selected += $Candidates[$index] }
        }
    }
    return $selected
}

function Select-Endpoints {
    <#
        Draws the screen of an action and lets the user check the devices for it.
        The affected ones start checked.
    #>
    param([array]$Endpoints, [string]$HeaderText, [string]$IntroText, [string]$ServiceName)

    # Active endpoints, plus inactive ones that are contaminated. Leaving the
    # latter out made the menu report contamination the user could not fix;
    # listing every inactive endpoint would bury the list in stale entries.
    $candidates = @($Endpoints | Where-Object {
        -not $_.IsRealtekNative -and ($_.IsActive -or $_.IsContaminated)
    })
    $affected = @($candidates | Where-Object { $_.IsContaminated })
    $state    = New-ListState -Checked ([bool[]]@($candidates | ForEach-Object { $_.IsContaminated }))
    $indent   = 8   # the arrow and the check box
    $note, $noteColor = if ($affected.Count -eq 0) { (T 'sel.noneAffected'), $script:TextColor } else { '', $script:TextColor }
    Clear-KeyBuffer

    while ($true) {
        Write-Header $HeaderText
        Write-Line "  $IntroText" $script:TextColor
        if ($candidates.Count -eq 0) {
            Write-Line ''
            Write-Line (T 'sel.noCandidates') 'DarkYellow'
            Wait-Menu
            return @()
        }

        Write-Section (T 'sel.title')
        if ($note) { Write-Line $note $noteColor; Write-Line '' }
        if (-not (Test-KeyInput)) { return @(Read-EndpointNumbers -Candidates $candidates -ServiceName $ServiceName) }

        $devices = @(Get-EndpointRows -Endpoints $candidates -ServiceName $ServiceName)
        $header  = Get-EndpointHeader
        $layout  = Get-TableLayout -Rows (@($header) + $devices) -Room ((Get-ScreenWidth) - $indent)
        $rows    = @($devices | ForEach-Object {
            [pscustomobject]@{ Key = ''; Description = ''; Heading = ''; Lines = @(Get-EndpointLines -Row $_ -Layout $layout) }
        })
        if ($layout) { Write-Segments (@(New-Segment (' ' * $indent)) + (Get-EndpointLines -Row $header -Layout $layout -IsHeader).Segments) }

        $answer = Read-List -Rows $rows -State $state -Hints (T 'sel.hints' @($script:MoveChars)) -Multi
        if ($null -eq $answer) { continue }
        if ($answer.Action -eq 'cancel') { return @() }
        if ($state.Checked -notcontains $true) { $note, $noteColor = (T 'sel.checkOne'), 'DarkYellow'; continue }
        for ($i = 0; $i -lt $candidates.Count; $i++) { if ($state.Checked[$i]) { $candidates[$i] } }
        return
    }
}

function Show-ActionResult {
    <#
        Ends an action by reading the devices again and saying how many are really
        clean and, when a service name is given, protected.
    #>
    param([array]$Selected, [string]$ServiceName, [string]$OneText, [string]$ManyText, [string]$Advice)

    $after = @(Get-AudioEndpoints)
    $done  = @($Selected | Where-Object {
        $chosen = $_
        $now    = @($after | Where-Object { $_.Kind -eq $chosen.Kind -and $_.Guid -eq $chosen.Guid })[0]
        $now -and -not $now.IsContaminated -and
        (-not $ServiceName -or (Get-BlockStatus -Endpoint $now -ServiceName $ServiceName))
    }).Count

    Write-Section (T 'result.section')
    Write-Line ''
    if ($done -lt $Selected.Count) {
        Write-Verdict ([pscustomobject]@{ Icon = $script:BadChar; Color = 'Red'; Text = (T 'result.failed' @(($Selected.Count - $done), $Selected.Count)); Advice = (T 'result.failedAdvice') })
        return
    }
    $text = if ($done -eq 1) { $OneText } else { $ManyText }
    Write-Verdict ([pscustomobject]@{ Icon = $script:GoodChar; Color = 'DarkGreen'; Text = $text; Advice = $Advice })
}

# ==============================================================================
#  ACTIONS
# ==============================================================================

function Show-ServiceDetail {
    param($Service)

    if (-not $Service) {
        Write-Line (T 'diag.serviceMissing') $script:TextColor
        return
    }

    Write-Line (T 'diag.serviceName'    @($Service.Name)) $script:TextColor
    Write-Line (T 'diag.serviceDisplay' @($Service.DisplayName)) $script:TextColor
    Write-Line (T 'diag.serviceState'   @($Service.State, $Service.StartMode)) $script:TextColor

    # Read the setting itself: sc.exe output is localized and was printed
    # raw, in the system language, whatever the interface language was.
    $sidType = 0
    try {
        $svcKey  = "HKLM:\SYSTEM\CurrentControlSet\Services\$($Service.Name)"
        $value   = (Get-ItemProperty -Path $svcKey -Name ServiceSidType -ErrorAction Stop).ServiceSidType
        if ($null -ne $value) { $sidType = [int]$value }
    } catch { $sidType = 0 }
    $sidText  = switch ($sidType) {
        1       { T 'diag.sidUnrestricted' }
        3       { T 'diag.sidRestricted' }
        default { T 'diag.sidNone' }
    }
    Write-Line (T 'diag.serviceSid' @($sidText)) $script:TextColor
}

function Show-Diagnosis {
    # The answer and the devices. The technical part has a screen of its own.
    param($Service, [array]$Endpoints)

    Write-Header (T 'diag.title')

    $serviceName  = if ($Service) { $Service.Name } else { '' }
    $summary      = Get-Summary -Service $Service -Endpoints $Endpoints

    Write-Line ''
    Write-Verdict -Verdict (Get-Verdict -Service $Service -Summary $summary)
    Write-Line ''
    Show-EndpointTable -Endpoints @(Get-RelevantEndpoints -Service $Service -Endpoints $Endpoints) -ServiceName $serviceName

    if (@($Endpoints | Where-Object { $_.IsContaminated -and -not $_.IsActive }).Count -gt 0) {
        Write-Line ''
        Write-Line (T 'diag.inactiveNote') 'DarkYellow'
    }
}

function Get-RelevantEndpoints {
    # Inactive endpoints only when there is something to say about them.
    param($Service, [array]$Endpoints)
    $Endpoints | Where-Object {
        $_.IsActive -or $_.IsContaminated -or
        ($Service -and -not $_.IsRealtekNative -and (Get-BlockStatus -Endpoint $_ -ServiceName $Service.Name))
    }
}

function Show-DiagnosisDetails {
    # Everything a bug report needs, with the names Windows uses.
    param($Service, [array]$Endpoints)

    Write-Header (T 'diag.detailsTitle')
    Write-Line (T 'diag.detailsNote') $script:TextColor
    Write-Line ''
    Write-Line (T 'diag.toolVersion' @($script:Version)) $script:TextColor
    Show-ServiceDetail -Service $Service
    Write-Line ''
    Show-Endpoints -Endpoints @(Get-RelevantEndpoints -Service $Service -Endpoints $Endpoints)

    foreach ($endpoint in @($Endpoints | Where-Object { $_.IsContaminated })) {
        Write-Line ''
        Write-Line "    >> $($endpoint.Kind) - $($endpoint.Name) $($endpoint.Guid)" $script:TextColor
        Show-ChainDetail -Endpoint $endpoint
        if ($Service) {
            $blocked = Get-BlockStatus -Endpoint $endpoint -ServiceName $Service.Name
            $text    = if ($blocked) { T 'diag.blockYes' } else { T 'diag.blockNo' }
            Write-Line ((T 'diag.blockActive') + $text) $script:TextColor
        }
    }
}

function Read-DiagnosisKey {
    # Returns 'details', 'back', or 'redraw' when the window was resized.
    if (-not (Test-KeyInput)) {
        if ("$(Read-Host)" -match '^\s*[Dd]') { return 'details' }
        return 'back'
    }
    while ($true) {
        $key = Read-Key
        if ($null -eq $key) { return 'redraw' }
        if ("$($key.Key)" -eq 'D') { return 'details' }
        if ('Enter', 'Escape' -contains "$($key.Key)") { return 'back' }
    }
}

function Invoke-Diagnosis {
    param($Service)

    $endpoints = @(Get-AudioEndpoints)
    $details   = $false
    Clear-KeyBuffer
    while ($true) {
        if ($details) { Show-DiagnosisDetails -Service $Service -Endpoints $endpoints }
        else          { Show-Diagnosis        -Service $Service -Endpoints $endpoints }

        Write-Line ''
        $hints = if ($details) { T 'diag.hintsDetails' } else { T 'diag.hints' }
        foreach ($line in @(Split-Hints -Text $hints -Width ((Get-ScreenWidth) - 2))) { Write-Line "  $line" 'DarkCyan' }

        $answer = Read-DiagnosisKey
        if ($answer -eq 'details') { $details = $true }
        if ($answer -eq 'back') {
            if (-not $details) { return }
            $details = $false
        }
    }
}

function Invoke-Cleanup {
    $endpoints = Get-AudioEndpoints
    $selected  = @(Select-Endpoints -Endpoints $endpoints -HeaderText (T 'clean.title') -IntroText (T 'clean.intro'))

    if ($selected.Count -eq 0) { return }

    Write-Line ''
    if (-not (Confirm-Action (T 'clean.confirm' @($selected.Count)))) {
        Write-Line (T 'common.cancelled') 'DarkYellow'; Wait-Menu; return
    }

    foreach ($endpoint in $selected) {
        Write-Line ''
        Write-Line ">> $(Get-EndpointTitle -Endpoint $endpoint)" $script:TextColor
        if (-not (Backup-Endpoint -Endpoint $endpoint)) {
            Write-Line (T 'backup.skipDevice') 'Red'
            continue
        }
        [void](Invoke-EndpointCleanup -Endpoint $endpoint)
    }

    Write-Line ''
    [void](Restart-AudioService -Ask)
    Show-ActionResult -Selected $selected -OneText (T 'clean.doneOne') -Advice (T 'clean.warnReturns') `
                      -ManyText (T 'clean.doneMany' @($selected.Count))

    Wait-Menu
}

function Invoke-Block {
    param($Service)

    if (-not $Service) {
        Write-Header (T 'block.title')
        Write-Line (T 'block.serviceMissing') 'DarkYellow'
        Wait-Menu; return
    }

    $endpoints = Get-AudioEndpoints
    $selected  = @(Select-Endpoints -Endpoints $endpoints -ServiceName $Service.Name `
                                    -HeaderText (T 'block.title') -IntroText (T 'block.intro'))

    if ($selected.Count -eq 0) { return }

    Write-Line ''
    if (-not (Confirm-Action (T 'block.confirm' @($selected.Count)))) {
        Write-Line (T 'common.cancelled') 'DarkYellow'; Wait-Menu; return
    }

    Write-Line ''
    Write-Section (T 'block.stopSection')
    try {
        $serviceState = Get-Service -Name $Service.Name
        if ($serviceState.Status -ne 'Stopped') {
            Stop-Service -Name $Service.Name -Force
            Start-Sleep -Seconds 2
            Write-Line (T 'block.stopped') 'DarkGreen'
        } else {
            Write-Line (T 'block.alreadyStopped') 'DarkGreen'
        }
    } catch {
        Write-Line (T 'common.warning' @($_.Exception.Message)) 'DarkYellow'
    }

    Write-Section (T 'block.sidSection')
    if (-not (Enable-ServiceSid -ServiceName $Service.Name)) {
        Write-Line (T 'block.sidAbort') 'Red'
        Wait-Menu; return
    }

    Write-Section (T 'block.applySection')
    foreach ($endpoint in $selected) {
        Write-Line ''
        Write-Line ">> $(Get-EndpointTitle -Endpoint $endpoint)" $script:TextColor

        if (-not (Backup-Endpoint -Endpoint $endpoint)) {
            Write-Line (T 'backup.skipDevice') 'Red'
            continue
        }
        if ($endpoint.IsContaminated) { [void](Invoke-EndpointCleanup -Endpoint $endpoint) }
        [void](Set-EndpointBlock -Endpoint $endpoint -ServiceName $Service.Name)
    }

    Write-Line ''
    [void](Restart-AudioService -Ask)

    Show-ActionResult -Selected $selected -ServiceName $Service.Name -OneText (T 'block.doneOne') `
                      -ManyText (T 'block.doneMany' @($selected.Count)) -Advice (T 'block.doneAdvice')

    if ($Service.StartMode -ne 'Auto') {
        Write-Line ''
        Write-Line "    $(T 'block.next1')" $script:TextColor
        Write-Line "    Set-Service -Name $($Service.Name) -StartupType Automatic" $script:TextColor -NoWrap
    }

    Wait-Menu
}

function Restart-AudioService {
    <#
        Restarts the Windows Audio service so the effects chain is reloaded.
        -Force takes the dependent services down and back up with it, which is
        what makes a registry change take effect without a reboot.
    #>
    param([switch]$Ask)

    if ($Ask -and -not (Confirm-Action (T 'audio.offer'))) {
        Write-Line (T 'audio.manualHint') $script:TextColor
        Write-Line '    Restart-Service Audiosrv -Force' $script:TextColor
        return $false
    }

    Write-Line (T 'audio.restarting') $script:TextColor
    try {
        Restart-Service -Name Audiosrv -Force -ErrorAction Stop
        Start-Sleep -Seconds 2
        Write-Line (T 'audio.done') 'DarkGreen'
        return $true
    } catch {
        Write-Line (T 'audio.failed' @($_.Exception.Message)) 'Red'
        Write-Line (T 'audio.manualHint') $script:TextColor
        Write-Line '    Restart-Service Audiosrv -Force' $script:TextColor
        return $false
    }
}

function Invoke-AudioRestart {
    Write-Header (T 'audio.title')

    Write-Line (T 'audio.explain') $script:TextColor
    Write-Line ''
    Write-Line (T 'audio.warn') 'DarkYellow'
    Write-Line ''

    if (-not (Confirm-Action (T 'audio.confirm'))) {
        Write-Line (T 'common.cancelled') 'DarkYellow'
        Wait-Menu; return
    }

    [void](Restart-AudioService)
    Wait-Menu
}

function Invoke-Revert {
    param($Service)

    Write-Header (T 'revert.title')

    if (-not $Service) {
        Write-Line (T 'svc.notFound') 'DarkYellow'
        Wait-Menu; return
    }

    $endpoints = Get-AudioEndpoints
    $blocked   = @($endpoints | Where-Object {
        Get-BlockStatus -Endpoint $_ -ServiceName $Service.Name
    })

    if ($blocked.Count -eq 0) {
        Write-Line (T 'revert.none') 'DarkYellow'
        Wait-Menu; return
    }

    Write-Section (T 'revert.section')
    Show-EndpointTable -Endpoints $blocked -ServiceName $Service.Name

    Write-Line ''
    if (-not (Confirm-Action (T 'revert.confirm') -DefaultNo)) {
        Write-Line (T 'common.cancelled') 'DarkYellow'; Wait-Menu; return
    }

    foreach ($endpoint in $blocked) {
        Write-Line ''
        Write-Line ">> $(Get-EndpointTitle -Endpoint $endpoint)" $script:TextColor
        [void](Remove-EndpointBlock -Endpoint $endpoint -ServiceName $Service.Name -RestoreOwner)
    }

    Write-Line ''
    Write-Line (T 'revert.aclNote') $script:TextColor
    Write-Line (T 'revert.sidNote') $script:TextColor
    Write-Line (T 'revert.sidDisable' @($Service.Name)) $script:TextColor -NoWrap

    Wait-Menu
}

function Invoke-ServiceControl {
    param($Service)

    if (-not $Service) {
        Write-Header (T 'svc.title')
        Write-Line (T 'svc.notFound') 'DarkYellow'
        Wait-Menu; return
    }

    # Re-read the live state; the cached object is from startup.
    try { $live = Get-Service -Name $Service.Name -ErrorAction Stop } catch { $live = $null }
    $state     = if ($live) { $live.Status } else { $Service.State }
    $startMode = (Get-CimInstance Win32_Service -Filter "Name='$($Service.Name)'" -ErrorAction SilentlyContinue).StartMode
    if (-not $startMode) { $startMode = $Service.StartMode }

    $rows = @(
        (New-MenuRow '1' (T 'svc.opt1') (T 'svc.opt1Desc') '')
        (New-MenuRow '2' (T 'svc.opt2') (T 'svc.opt2Desc') '')
        (New-MenuRow '3' (T 'svc.opt3') (T 'svc.opt3Desc') '')
        (New-MenuRow '0' (T 'menu.back') (T 'menu.backDesc') '')
    )
    # These act at once, so a stray ENTER must only go back.
    $list = New-ListState -Index ($rows.Count - 1)
    Clear-KeyBuffer

    do {
        Write-Header (T 'svc.title')
        Write-Line (T 'svc.name'    @($Service.Name)) $script:TextColor
        Write-Line (T 'svc.state'   @($state)) $script:TextColor
        Write-Line (T 'svc.startup' @($startMode)) $script:TextColor
        Write-Line ''
        Write-Line (T 'svc.warn1') 'DarkYellow'
        Write-Line (T 'svc.warn3') 'DarkGreen'
        Write-Line ''
        $answer = Read-List -Rows $rows -State $list -Hints (T 'menu.hintsMore' @($script:MoveChars))
    } while ($null -eq $answer -or $answer.Action -eq 'other')
    $choice = $answer.Key

    try {
        switch ($choice) {
            '1' {
                Stop-Service -Name $Service.Name -Force -ErrorAction SilentlyContinue
                Set-Service  -Name $Service.Name -StartupType Disabled
                Write-Line ''
                Write-Line (T 'svc.doneDisabled') 'DarkGreen'
            }
            '2' {
                Set-Service   -Name $Service.Name -StartupType Automatic
                Start-Service -Name $Service.Name -ErrorAction SilentlyContinue
                Write-Line ''
                Write-Line (T 'svc.doneEnabled') 'DarkGreen'
            }
            '3' {
                Stop-Service -Name $Service.Name -Force
                Write-Line ''
                Write-Line (T 'svc.doneStopped') 'DarkGreen'
            }
            default { return }
        }
    } catch {
        Write-Line (T 'common.error' @($_.Exception.Message)) 'Red'
    }

    Wait-Menu
}

function Show-Backups {
    Write-Header (T 'backup.title')

    if (-not (Test-Path $script:BackupFolder)) {
        Write-Line (T 'backup.noneYet') 'DarkYellow'
        Write-Line (T 'backup.expectedPath' @($script:BackupFolder)) $script:TextColor
        Wait-Menu; return
    }

    $files = @(Get-ChildItem -Path $script:BackupFolder -Filter '*.reg' -ErrorAction SilentlyContinue |
               Sort-Object LastWriteTime -Descending)

    Write-Line (T 'backup.folder' @($script:BackupFolder)) $script:TextColor -NoWrap
    Write-Line ''

    if ($files.Count -eq 0) {
        Write-Line (T 'backup.folderEmpty') 'DarkYellow'
    } else {
        foreach ($file in $files) {
            Write-Host ("    {0:yyyy-MM-dd HH:mm}  " -f $file.LastWriteTime) `
                       -NoNewline -ForegroundColor $script:TextColor
            Write-Host $file.Name -ForegroundColor $script:TextColor
        }

        Write-Line ''
        Write-Line (T 'backup.restoreHint') $script:TextColor
        Write-Line ('    reg.exe import "' + (Join-Path $script:BackupFolder $files[0].Name) + '"') $script:TextColor -NoWrap
        Write-Line ''
        Write-Line (T 'backup.restoreNote') $script:TextColor
    }

    Wait-Menu
}

function Show-About {
    Write-Header (T 'about.title')

    Write-Line (T 'about.sympTitle') $script:TextColor
    Write-Line (T 'about.symp') $script:TextColor

    Write-Line ''
    Write-Line (T 'about.causeTitle') $script:TextColor
    Write-Line (T 'about.cause') $script:TextColor
    Write-Line ''
    Write-Line (T 'about.regNote') $script:TextColor
    Write-Line '    HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio' 'DarkCyan' -NoWrap
    Write-Line '         \Render|Capture\{endpoint}\FxProperties' 'DarkCyan'

    Write-Line ''
    Write-Line (T 'block.howTitle') $script:TextColor
    Write-Line (T 'block.how1') $script:TextColor
    Write-Line (T 'block.how2') $script:TextColor

    Write-Line ''
    Write-Line (T 'block.notTitle') $script:TextColor
    Write-Line (T 'block.not1') $script:TextColor
    Write-Line (T 'block.not2') $script:TextColor
    Write-Line (T 'block.not3') $script:TextColor

    Write-Line ''
    Write-Line (T 'about.orderTitle') $script:TextColor
    Write-Line (T 'about.order1') $script:TextColor
    Write-Line (T 'about.order2') $script:TextColor
    Write-Line (T 'about.order3') $script:TextColor
    Write-Line (T 'about.order4') $script:TextColor

    Write-Line ''
    Write-Line (T 'about.failTitle') $script:TextColor
    Write-Line (T 'about.fail') $script:TextColor

    Write-Line ''
    Write-Line (T 'about.warnTitle') 'DarkYellow'
    Write-Line (T 'about.warn') 'DarkYellow'

    Wait-Menu
}

# ==============================================================================
#  MENU
# ==============================================================================

function Get-Summary {
    <#
        Counts how many endpoints are contaminated, how many carry the block, and
        how many are contaminated in spite of it. Reads the endpoints when they
        are not given.
    #>
    param($Service, [array]$Endpoints)

    if (-not $PSBoundParameters.ContainsKey('Endpoints')) { $Endpoints = @(Get-AudioEndpoints) }
    $contaminated = @($Endpoints | Where-Object { $_.IsContaminated })

    $blocked = @()
    if ($Service) {
        $blocked = @($Endpoints | Where-Object {
            -not $_.IsRealtekNative -and
            (Get-BlockStatus -Endpoint $_ -ServiceName $Service.Name)
        })
    }

    return [pscustomobject]@{
        Contaminated = $contaminated.Count
        Blocked      = $blocked.Count
        NotHeld      = @($blocked | Where-Object { $_.IsContaminated }).Count
    }
}

function Get-Verdict {
    <#
        Turns the counts into what the user needs: what is going on, and which
        option to use, if any. Option is the key of the menu row to recommend.
    #>
    param($Service, $Summary)

    $count = $Summary.Contaminated
    if ($count -gt 0) {
        $text = if ($count -eq 1) { T 'verdict.affectedOne' } else { T 'verdict.affectedMany' @($count) }
        $advice, $option = if (-not $Service)                { (T 'verdict.adviseClean'), '2' }
                           elseif ($Summary.NotHeld -eq $count) { (T 'verdict.adviseNotHeld'), '7' }
                           else                              { (T 'verdict.adviseBlock'), '3' }
        return [pscustomobject]@{ Icon = $script:BadChar; Color = 'Red'; Text = $text; Advice = $advice; Option = $option }
    }

    if (-not $Service) {
        return [pscustomobject]@{ Icon = $script:DotChar; Color = $script:TextColor; Text = (T 'verdict.noService'); Advice = (T 'verdict.adviseNoService'); Option = '' }
    }

    # The service state says nothing here: it runs at startup and now and then,
    # so finding it stopped is normal and the block does not need it running.
    $advice = if ($Summary.Blocked -eq 0) { T 'verdict.adviseLater' } else { T 'verdict.protectedCount' @($Summary.Blocked) }
    return [pscustomobject]@{ Icon = $script:GoodChar; Color = 'DarkGreen'; Text = (T 'verdict.clean'); Advice = $advice; Option = '' }
}

function Write-Verdict {
    param($Verdict)
    Write-Field -Label "  $($Verdict.Icon) " -Value $Verdict.Text -LabelWidth 4 -LabelColor $Verdict.Color -ValueColor $script:TextColor
    if ($Verdict.Advice) { Write-Line "    $($Verdict.Advice)" }
}

function Write-Banner {
    $version = "v$($script:Version)"
    $inner   = [Math]::Min((Get-ScreenWidth), 64) - 4
    $edge    = $script:LineChar * $inner
    $gap     = ' ' * [Math]::Max(1, $inner - 4 - $script:ToolName.Length - $version.Length)
    $corner  = $script:CornerChars
    # In a short window the frame gives its lines to the options.
    $framed  = (Get-ScreenHeight) -ge 28

    if ($framed) {
        Write-Host ''
        Write-Host "  $($corner[0])$edge$($corner[1])" -ForegroundColor DarkCyan
        Write-Host "  $($corner[4])" -NoNewline -ForegroundColor DarkCyan
    }
    Write-Host "  $($script:ToolName)" -NoNewline -ForegroundColor DarkCyan
    Write-Host "$gap$version  " -NoNewline:$framed -ForegroundColor DarkCyan
    if ($framed) {
        Write-Host $corner[4] -ForegroundColor DarkCyan
        Write-Host "  $($corner[2])$edge$($corner[3])" -ForegroundColor DarkCyan
    }
    Write-Host ''
}

function Get-MenuRows {
    # The numbers are the ones of every release, so they are not in order.
    param([string]$Recommended)

    New-MenuRow '1' (T 'menu.opt1') (T 'menu.opt1Desc') $Recommended
    New-MenuRow '3' (T 'menu.opt3') (T 'menu.opt3Desc') $Recommended
    New-MenuRow '4' (T 'menu.opt4') (T 'menu.opt4Desc') $Recommended
    New-MenuRow '2' (T 'menu.opt2') (T 'menu.opt2Desc') $Recommended -Heading (T 'menu.groupOther')
    New-MenuRow '5' (T 'menu.opt5') (T 'menu.opt5Desc') $Recommended
    New-MenuRow '6' (T 'menu.opt6') (T 'menu.opt6Desc') $Recommended
    New-MenuRow '7' (T 'menu.opt7') (T 'menu.opt7Desc') $Recommended
    New-MenuRow '8' (T 'menu.opt8') (T 'menu.opt8Desc') $Recommended
    New-MenuRow '9' (T 'menu.opt9') (T 'menu.opt9Desc') $Recommended
    New-MenuRow '0' (T 'menu.exit') (T 'menu.exitDesc') $Recommended
}

function Show-Menu {
    # Everything above the rows. Read-List draws those.
    param($Verdict)

    Clear-Host
    Write-Banner
    Write-Verdict -Verdict $Verdict
    Write-Host ''
    Write-Line "  $(T 'menu.question')" $script:TextColor
}

function Read-Menu {
    # Shows the menu until an option is confirmed, and returns its number. What
    # is recommended starts as the current row.
    param($Service, $Summary)

    $verdict = Get-Verdict -Service $Service -Summary $Summary
    $rows    = @(Get-MenuRows -Recommended $verdict.Option)
    $state   = New-ListState -Index ([Math]::Max(0, (Find-RowIndex -Rows $rows -Key $verdict.Option)))

    do {
        Show-Menu -Verdict $verdict
        $answer = Read-List -Rows $rows -State $state -Hints (T 'menu.hints' @($script:MoveChars))
    } while ($null -eq $answer -or $answer.Action -ne 'pick')
    return $answer.Key
}

function Select-Language {
    # Asks for the interface language. The one guessed from the system starts as
    # the current row, so ENTER is enough.
    $rows = @(
        (New-MenuRow '1' (T 'lang.optionEn') '' '')
        (New-MenuRow '2' (T 'lang.optionPt') '' '')
    )
    $state = New-ListState -Index ([int]($script:Language -eq 'pt'))
    Clear-KeyBuffer

    do {
        Clear-Host
        Write-Banner
        Write-Line "  $(T 'lang.prompt')" $script:TextColor
        Write-Host ''
        $answer = Read-List -Rows $rows -State $state -Hints (T 'menu.hints' @($script:MoveChars))
    } while ($null -eq $answer -or $answer.Action -eq 'other')

    $script:Language = if ($state.Index -eq 1) { 'pt' } else { 'en' }
}

# ==============================================================================
#  ENTRY POINT
# ==============================================================================

# Language: explicit parameter wins; otherwise guess from the culture. The guess
# is confirmed with the user only once elevated, so it is asked a single time.
if ($requestedLanguage) {
    $script:Language = $requestedLanguage
} else {
    $culture = ''
    try { $culture = (Get-Culture).Name } catch { }
    $script:Language = if ($culture -like 'pt*') { 'pt' } else { 'en' }
}

$isAdministrator = Test-Administrator

# $PSCommandPath is empty when the code was pasted into a console instead of run
# from the file, and then there is nothing to reopen. -Relaunched prevents a loop
# on systems where the new process does not get administrator rights either.
if (-not $isAdministrator -and $PSCommandPath -and -not $Relaunched) {
    Write-Host ''
    Write-Host (T 'admin.requesting') -ForegroundColor DarkYellow
    if (Start-ElevatedCopy -ScriptPath $PSCommandPath -RequestedLanguage $requestedLanguage) {
        Write-Host (T 'admin.opened') -ForegroundColor DarkGreen
        exit 0
    }
    Write-Host ''
    Write-Host (T 'admin.denied') -ForegroundColor Red
    Write-Host (T 'admin.deniedHint') -ForegroundColor DarkYellow
    Write-Host ''
    exit 1
}

if (-not $isAdministrator) {
    Write-Host ''
    Write-Host (T 'admin.required') -ForegroundColor Red
    Write-Host ''
    Write-Host (T 'admin.howTitle') -ForegroundColor DarkYellow
    Write-Host (T 'admin.how1') -ForegroundColor $script:TextColor
    Write-Host (T 'admin.how2') -ForegroundColor $script:TextColor
    Write-Host (T 'admin.how3') -ForegroundColor $script:TextColor
    Write-Host (T 'admin.how4') -ForegroundColor $script:TextColor
    Write-Host ''
    Write-Host (T 'admin.policyHint') -ForegroundColor DarkYellow
    Write-Host '    Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass' -ForegroundColor $script:TextColor
    Write-Host ''
    exit 1
}

if (-not $requestedLanguage) { Select-Language }

# Enable the token privileges needed to take ownership of TrustedInstaller keys.
[void](Initialize-Privileges)

Write-Host ''
Write-Host (T 'common.detecting') -ForegroundColor $script:TextColor

while ($true) {
    # Read again on every pass: blocking stops the service, and a state cached
    # at startup would keep reporting it as running.
    $service = Find-RealtekService
    $summary = Get-Summary -Service $service
    Clear-KeyBuffer

    switch (Read-Menu -Service $service -Summary $summary) {
        # The menu may have been open for a while, so do not reuse its reading.
        '1' { Invoke-Diagnosis      -Service (Find-RealtekService) }
        '2' { Invoke-Cleanup }
        '3' { Invoke-Block          -Service $service }
        '4' { Invoke-Revert         -Service $service }
        '5' { Invoke-ServiceControl -Service $service }
        '6' { Show-Backups }
        '7' { Show-About }
        '9' { Invoke-AudioRestart }
        '8' { $script:Language = if ($script:Language -eq 'pt') { 'en' } else { 'pt' } }
        '0' {
              Write-Host ''
              Write-Host (T 'common.bye') -ForegroundColor DarkCyan
              Write-Host ''
              exit 0
            }
        default { }
    }
}
