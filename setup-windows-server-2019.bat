@echo off
setlocal EnableExtensions EnableDelayedExpansion
title Pos-formatacao - Windows Server 2019

rem ============================================================
rem  CONFIGURACAO
rem ============================================================
set "SERVIDOR=192.168.0.250"
set "COMPARTILHAMENTO=\\%SERVIDOR%\Volume_1"
set "PASTA_LOCAL=C:\PosFormatacao"
set "SCRIPT_LOCAL=%PASTA_LOCAL%\setup.bat"
set "TAREFA=PosFormatacao_Fase2"
set "LOG=%PASTA_LOCAL%\log.txt"

rem Chaves de licenca ORIGINAIS (opcional). Deixe vazio para pular a ativacao.
rem Exemplo: set "CHAVE_WINDOWS=XXXXX-XXXXX-XXXXX-XXXXX-XXXXX"
set "CHAVE_WINDOWS="
set "CHAVE_OFFICE="

rem Parametros de instalacao silenciosa (sem "Proximo"/"Concluir")
set "ARGS_ADOBE=/sAll /rs /rps /msi /norestart /quiet EULA_ACCEPT=YES"
set "ARGS_ULTRA=/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-"

rem ============================================================
rem  1) Garante que esta rodando como Administrador
rem ============================================================
net session >nul 2>&1
if errorlevel 1 (
    echo Solicitando permissao de Administrador...
    if "%~1"=="" (
        powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    ) else (
        powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList '%~1' -Verb RunAs"
    )
    exit /b
)

if not exist "%PASTA_LOCAL%" mkdir "%PASTA_LOCAL%"

if /i "%~1"=="fase2" goto FASE2

rem ============================================================
rem  FASE 1 - Ativar SMB 1.0 e reiniciar
rem ============================================================
:FASE1
echo ============================================================
echo  FASE 1 - Ativando SMB 1.0
echo ============================================================
echo [%date% %time%] Fase 1 iniciada >> "%LOG%"

rem Copia este script para um local fixo (vai rodar de novo apos reiniciar)
if /i not "%~f0"=="%SCRIPT_LOCAL%" copy /y "%~f0" "%SCRIPT_LOCAL%" >nul

rem Permite acesso a compartilhamentos sem senha (guest) - comum em NAS
reg add "HKLM\SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters" /v AllowInsecureGuestAuth /t REG_DWORD /d 1 /f >nul

rem Verifica se o SMB1 ja esta instalado
powershell -NoProfile -Command "if ((Get-WindowsFeature FS-SMB1).Installed) { exit 0 } else { exit 1 }"
if not errorlevel 1 (
    echo SMB 1.0 ja esta ativo. Indo direto para a instalacao dos programas...
    goto FASE2
)

echo Instalando o recurso SMB 1.0/CIFS...
powershell -NoProfile -Command "Install-WindowsFeature FS-SMB1 | Out-Null"
dism /online /enable-feature /featurename:SMB1Protocol /all /norestart >nul 2>&1
sc.exe config lanmanworkstation depend= bowser/mrxsmb10/mrxsmb20/nsi >nul 2>&1
sc.exe config mrxsmb10 start= auto >nul 2>&1

rem Agenda a Fase 2 para rodar automaticamente no proximo logon
schtasks /create /tn "%TAREFA%" /tr "\"%SCRIPT_LOCAL%\" fase2" /sc onlogon /rl highest /f >nul
if errorlevel 1 (
    echo ERRO ao agendar a fase 2. Apos reiniciar, execute manualmente:
    echo   "%SCRIPT_LOCAL%" fase2
    pause
)

echo [%date% %time%] SMB1 ativado, reiniciando >> "%LOG%"
echo.
echo O computador sera reiniciado em 15 segundos...
echo Faca logon novamente com o mesmo usuario para continuar.
shutdown /r /t 15 /c "Reiniciando para ativar o SMB 1.0"
exit /b

rem ============================================================
rem  FASE 2 - Esperar rede, acessar o NAS e instalar programas
rem ============================================================
:FASE2
schtasks /delete /tn "%TAREFA%" /f >nul 2>&1
echo [%date% %time%] Fase 2 iniciada >> "%LOG%"

echo ============================================================
echo  FASE 2 - Aguardando a conexao de rede/internet
echo ============================================================
set /a TENTATIVAS=0
:ESPERA_REDE
set /a TENTATIVAS+=1
ping -n 1 -w 1000 %SERVIDOR% >nul 2>&1
if errorlevel 1 goto AGUARDA
ping -n 1 -w 1000 8.8.8.8 >nul 2>&1
if errorlevel 1 goto AGUARDA
goto REDE_OK
:AGUARDA
echo Sem conexao ainda... tentativa !TENTATIVAS!
if !TENTATIVAS! geq 60 (
    echo.
    echo A rede/internet nao conectou apos ~5 minutos.
    echo Verifique o cabo/IP e pressione uma tecla para tentar de novo.
    pause
    set /a TENTATIVAS=0
)
timeout /t 5 /nobreak >nul
goto ESPERA_REDE

:REDE_OK
echo Rede e internet conectadas!
echo.

rem Conecta ao compartilhamento (se pedir senha, solicita ao usuario)
net use "%COMPARTILHAMENTO%" >nul 2>&1
if not exist "%COMPARTILHAMENTO%\" (
    echo Nao foi possivel acessar %COMPARTILHAMENTO% sem senha.
    set /p "NAS_USER=Usuario do NAS: "
    net use "%COMPARTILHAMENTO%" * /user:!NAS_USER! /persistent:no
)
if not exist "%COMPARTILHAMENTO%\" (
    echo ERRO: nao foi possivel acessar %COMPARTILHAMENTO%
    echo [%date% %time%] ERRO acesso ao compartilhamento >> "%LOG%"
    pause
    exit /b 1
)

rem Localiza as pastas (usa curinga para evitar problema com acentos)
set "PASTA_FORMAT="
for /d %%D in ("%COMPARTILHAMENTO%\formata*") do set "PASTA_FORMAT=%%~fD"
set "PASTA_OFFICE="
for /d %%D in ("%COMPARTILHAMENTO%\office*") do set "PASTA_OFFICE=%%~fD"

rem ------------------------------------------------------------
rem  Pasta FORMATACAO
rem ------------------------------------------------------------
echo ============================================================
echo  Pasta formatacao: !PASTA_FORMAT!
echo ============================================================
if not defined PASTA_FORMAT (
    echo ERRO: pasta "formatacao" nao encontrada em %COMPARTILHAMENTO%
    pause
    goto OFFICE
)

call :EXECUTAR "!PASTA_FORMAT!" "*Adobe*"     "Adobe Reader"  "%ARGS_ADOBE%"

echo Copiando AnyDesk para a Area de Trabalho...
set "ANYDESK_OK="
for %%F in ("!PASTA_FORMAT!\*AnyDesk*.exe") do (
    copy /y "%%~fF" "%PUBLIC%\Desktop\" >nul
    copy /y "%%~fF" "%USERPROFILE%\Desktop\" >nul
    set "ANYDESK_OK=1"
)
if defined ANYDESK_OK (echo   AnyDesk copiado.) else (echo   AVISO: AnyDesk nao encontrado.)

call :EXECUTAR "!PASTA_FORMAT!" "*Ultra*"     "UltraViewer"   "%ARGS_ULTRA%"

rem ------------------------------------------------------------
rem  Pasta OFFICE
rem ------------------------------------------------------------
:OFFICE
echo ============================================================
echo  Pasta office: !PASTA_OFFICE!
echo ============================================================
if not defined PASTA_OFFICE (
    echo ERRO: pasta "office" nao encontrada em %COMPARTILHAMENTO%
    goto NINITE
)
rem O instalador do Office (Click-to-Run) nao tem botao "Proximo": ele instala sozinho
call :EXECUTAR "!PASTA_OFFICE!" "*OfficeSetup2024*" "Office 2024"
rem Fecha a janela final "Tudo pronto" do Office, se ainda estiver aberta
taskkill /im OfficeSetup*.exe /f >nul 2>&1

rem ------------------------------------------------------------
rem  Ninite por ultimo: a versao gratuita ja instala sozinha (sem
rem  "Proximo"). Roda em segundo plano para nao travar o script.
rem ------------------------------------------------------------
:NINITE
if defined PASTA_FORMAT (
    call :EXECUTAR "!PASTA_FORMAT!" "*Ninite*" "Ninite 2026" "" "nowait"
)

rem ------------------------------------------------------------
rem  Ativacao com chave original (somente se preenchida acima)
rem ------------------------------------------------------------
if defined CHAVE_WINDOWS (
    echo Ativando o Windows com a chave informada...
    cscript //nologo %SystemRoot%\System32\slmgr.vbs /ipk %CHAVE_WINDOWS% >> "%LOG%" 2>&1
    cscript //nologo %SystemRoot%\System32\slmgr.vbs /ato >> "%LOG%" 2>&1
)
if defined CHAVE_OFFICE (
    set "OSPP="
    for %%P in ("%ProgramFiles%\Microsoft Office\Office16\OSPP.VBS" "%ProgramFiles(x86)%\Microsoft Office\Office16\OSPP.VBS") do if exist "%%~P" set "OSPP=%%~P"
    if defined OSPP (
        echo Ativando o Office com a chave informada...
        cscript //nologo "!OSPP!" /inpkey:%CHAVE_OFFICE% >> "%LOG%" 2>&1
        cscript //nologo "!OSPP!" /act >> "%LOG%" 2>&1
    ) else (
        echo AVISO: OSPP.VBS nao encontrado. Ative o Office entrando com a conta Microsoft.
    )
)

:FIM
echo.
echo ============================================================
echo  Concluido! Esta janela fecha sozinha em 30 segundos.
echo ============================================================
echo [%date% %time%] Fase 2 concluida >> "%LOG%"
timeout /t 30 >nul
exit /b 0

rem ============================================================
rem  Sub-rotina: executa o primeiro .exe/.msi que casar com o padrao
rem  %1 = pasta   %2 = padrao   %3 = nome amigavel
rem  %4 = parametros silenciosos   %5 = "nowait" para nao esperar
rem ============================================================
:EXECUTAR
set "ESPERA=/wait"
if /i "%~5"=="nowait" set "ESPERA="
set "ACHOU="
for %%F in ("%~1\%~2.exe" "%~1\%~2.msi") do (
    if not defined ACHOU (
        set "ACHOU=1"
        echo Executando %~3: %%~nxF
        echo [%date% %time%] Executando %%~nxF >> "%LOG%"
        if /i "%%~xF"==".msi" (
            start "" !ESPERA! msiexec /i "%%~fF" /qn /norestart
        ) else (
            start "" !ESPERA! "%%~fF" %~4
        )
    )
)
if not defined ACHOU (
    echo   AVISO: %~3 nao encontrado em %~1
    echo [%date% %time%] NAO encontrado: %~3 >> "%LOG%"
)
exit /b 0
