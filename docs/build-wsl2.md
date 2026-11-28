# Build di Nonux su Windows con WSL2

Guida passo per passo, da un Windows senza niente di installato fino alla
verifica di musl con mimalloc. Scritta per il laptop di sviluppo (Samsung
Galaxy Book4, x86_64, 16 GB di RAM, SSD da 512 GB), vale per qualsiasi PC
x86_64 con Windows 11. 28 novembre 2026.

Servono queste build in locale perché l'ambiente cloud del progetto non può
scaricare sorgenti da GitHub fuori dai nostri repository: mimalloc (per musl)
e, nel passo successivo, LLVM.

**Tempo:** circa un'ora la prima volta. Quasi tutto è attesa: installazione di
WSL, aggiornamenti, download dell'ambiente di build di Chimera (circa 600 MB).

**Come leggere la guida.** I riquadri grigi contengono comandi da copiare e
incollare. Per incollare, sia in PowerShell sia nel terminale di Debian, premi
`Ctrl` + `V`; se non funziona, fai clic con il tasto destro nella finestra
(e, se compare un menu, scegli **Incolla**). Dopo ogni comando aspetta che ricompaia il prompt (la
riga che finisce con `>` in PowerShell o con `$` in Debian) prima di
incollare il successivo.

## Le scelte, in breve

- **WSL2 con Debian 13.** Ha già tutto quello che chiede cbuild: Python 3.13
  (serve 3.12 o più recente), `bubblewrap`, `git`, `openssl`. A differenza di
  Ubuntu non limita i namespace utente con AppArmor, che sono proprio quello
  che usano cbuild e `bwrap`. Manca solo apk-tools 3, che si scarica statico
  da Chimera (passo 9), e `ruff`, che si installa con `pipx` (passo 7).
- **12 GB di RAM a WSL.** Di default WSL2 ne prende metà, cioè 8 GB. Con 12
  ne restano 4 a Windows, che bastano se durante le build tieni aperti solo
  il terminale e il browser. In più 8 GB di swap, utili per LLVM.
- **Lavorare nella home di Linux,** mai in `C:\` (che in WSL si vede come
  `/mnt/c`). Lì i file sono molto più lenti e i permessi Unix non funzionano:
  cbuild fallirebbe.
- **Spazio libero su `C:`: almeno 60 GB, meglio 100.** Il disco di Linux è un
  file dentro `C:` che cresce man mano. Per musl bastano pochi GB; LLVM e le
  fasi successive ne useranno decine. `image/check-host.sh` chiede 100 GB, ma
  dentro WSL vede la dimensione massima del disco virtuale, non lo spazio
  vero di `C:`: per questo il controllo si fa da Windows (passo 1).

## Parte 1 — Windows

### 1. Controlla spazio e virtualizzazione

**Spazio.** Apri Esplora file (icona della cartella gialla nella barra in
basso, oppure tasti `Windows` + `E`). Clicca **Questo PC** nella colonna a
sinistra. Sotto **Disco locale (C:)** è scritto quanti GB sono liberi:
devono essere almeno 60.

**Virtualizzazione.** Premi `Ctrl` + `Maiusc` + `Esc` per aprire Gestione
attività. Clicca l'icona **Prestazioni** nella colonna a sinistra (quella che
sembra un piccolo grafico), poi **CPU**. In basso a destra deve esserci
**Virtualizzazione: Abilitato**.

Se c'è scritto *Disabilitato*, va attivata nel BIOS: riavvia il PC e, appena
compare il logo Samsung, premi più volte `F2`. Cerca la voce *Intel
Virtualization Technology* (di solito sotto *Advanced*), mettila su
*Enabled*, poi `F10` per salvare e uscire. Se non la trovi, fermati e
scrivimi nel thread.

### 2. Installa WSL2 e Debian

1. Clicca il pulsante **Start** (il logo di Windows nella barra in basso).
2. Scrivi `powershell`. Nei risultati compare **Windows PowerShell**: fai clic
   con il tasto **destro** e scegli **Esegui come amministratore**. Alla
   domanda "Consentire all'app di apportare modifiche?" rispondi **Sì**.
3. Nella finestra blu, incolla:

   ```
   wsl --install -d Debian
   ```

4. Quando finisce, se chiede di riavviare, riavvia il PC.

Se il comando risponde che WSL è già installato, va bene lo stesso: esegui
`wsl --update` e poi di nuovo `wsl --install -d Debian`.

### 3. Primo avvio di Debian

Dopo il riavvio si apre da sola una finestra nera con Debian (se non si
apre: **Start**, scrivi `Debian`, clicca **Debian**). La prima volta chiede:

- `Enter new UNIX username:` scrivi un nome breve tutto minuscolo, senza
  spazi, per esempio `vic`, e premi Invio.
- `New password:` scegli una password e premi Invio. Mentre la scrivi **non
  compare niente**, nemmeno asterischi: è normale. Poi la ripete
  (`Retype new password:`).

Questa password è quella che ti chiederà `sudo` più avanti: segnatela.

Quando vedi una riga come `vic@NomePC:~$` Debian è pronto. Chiudi questa
finestra: prima va configurata la memoria.

### 4. Assegna 12 GB di RAM a WSL

Apri **PowerShell normale**, questa volta senza amministratore: **Start**,
scrivi `powershell`, clicca **Windows PowerShell**. Incolla tutto il blocco
insieme:

```
@"
[wsl2]
memory=12GB
swap=8GB
"@ | Set-Content -Encoding ascii "$env:USERPROFILE\.wslconfig"
wsl --shutdown
```

Il primo comando crea il file `.wslconfig` nella tua cartella utente, il
secondo spegne WSL perché alla riaccensione legga il file. Non risponde
niente: è normale.

Controlla che Debian sia in WSL **2**:

```
wsl -l -v
```

Nella riga di Debian la colonna `VERSION` deve valere `2`. Se vale `1`:
`wsl --set-version Debian 2`.

### 5. Evita che il PC vada in sospensione durante le build

Le build lunghe (LLVM) si interrompono se il PC va in sospensione. **Start** →
**Impostazioni** (l'ingranaggio) → **Sistema** → **Alimentazione e batteria**
→ **Schermo, sospensione e ibernazione** (in alcune versioni **Timeout per
schermo e sospensione**). Alla voce *Con alimentazione collegata, metti il
dispositivo in sospensione dopo* scegli **Mai**. Durante le build tieni il PC
collegato alla corrente.

## Parte 2 — Debian

Da qui in poi tutti i comandi vanno nella finestra di Debian: **Start**,
scrivi `Debian`, clicca **Debian**.

### 6. Controlla la memoria

```
free -h
```

Nella riga `Mem:` la colonna `total` deve essere circa `11Gi` o `12Gi`, nella
riga `Swap:` circa `8.0Gi`. Se vedi circa `7Gi`, il passo 4 non ha avuto
effetto: ripetilo e scrivimi se non cambia.

### 7. Installa gli strumenti

Incolla questi tre comandi uno alla volta. Il primo chiede la password del
passo 3.

```
sudo apt update && sudo apt full-upgrade -y
```

```
sudo apt install -y git bubblewrap openssl python3 python3-pytest pipx curl ca-certificates binutils mandoc
```

```
pipx install ruff && pipx ensurepath
```

Poi **chiudi la finestra di Debian e riaprila**, così trova `ruff`. Prova:

```
ruff --version
```

Deve rispondere con un numero di versione, per esempio `ruff 0.14.0`.

### 8. Scarica Nonux

Nella home di Linux (la cartella in cui si apre il terminale, `~`):

```
cd ~
git clone --recurse-submodules https://github.com/vic0824/-Nonux.git
cd ./-Nonux
```

Il nome della cartella inizia con un trattino, per questo serve `./` per
entrarci. `--recurse-submodules` scarica anche `cports`.

### 9. Installa apk statico

cbuild ha bisogno di apk-tools 3, che Debian non ha. Si scarica il binario
statico di Chimera e se ne controlla l'impronta:

```
cd ~
curl -LO https://repo.chimera-linux.org/apk/latest/apk-x86_64.static
curl -L https://repo.chimera-linux.org/apk/latest/sha256sums.txt | grep x86_64 | sha256sum -c
```

L'ultima riga deve dire `apk-x86_64.static: OK`. Se dice `FAILED`, fermati e
scrivimi. Altrimenti:

```
sudo install -m 755 apk-x86_64.static /usr/local/bin/apk
rm apk-x86_64.static
apk --version
```

Deve rispondere `apk-tools 3.` seguito dal resto della versione.

### 10. Controlla i requisiti

```
cd ~/-Nonux
image/check-host.sh
```

Per ora contano le sezioni **Sistema** e **Compilazione dei pacchetti
(cbuild)**: tutte le righe devono iniziare con `ok`. Sono normali:

- `avviso memoria: ... (cbuild consiglia 2 GB per thread ...)`: con 12 GB
  non arriviamo a 2 GB per thread. Per musl non conta; per LLVM si ridurrà il
  numero di job.
- `avviso WSL2: ... controllare lo spazio libero su C: da Windows`: l'hai già
  fatto al passo 1.
- Le righe `MANCA` delle sezioni **Macchina virtuale** (KVM, QEMU, firmware
  EFI) e **Documentazione e test**: servono dalla fase 2.

Se una riga di **Compilazione dei pacchetti** dice `MANCA`, copiamela nel
thread.

## Parte 3 — Build e verifica di musl

### 11. Prepara cbuild

```
cd ~/-Nonux/cports
./cbuild keygen
./cbuild binary-bootstrap
```

`keygen` crea la chiave con cui cbuild firma i pacchetti; `binary-bootstrap`
scarica l'ambiente di build di Chimera (qualche minuto). Alla fine deve
comparire `cbuild: container set up successfully!`.

### 12. Costruisci base-files e musl

```
CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/base-files
CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/musl
```

Durante la build di musl cbuild scarica musl e mimalloc. Nell'elenco delle
patch deve comparire, per ultima, `patching: 0001-percorsi-senza-usr.patch`.

### 13. Verifica

```
cd ~/-Nonux
image/verifica-musl.sh
```

Lo script installa i pacchetti in una radice vuota (`/tmp/radice-nonux`),
controlla le cartelle e la libc, compila un piccolo programma con il clang di
cbuild e lo esegue in quella radice. Chiede la password per i passi con
`sudo`.

Risultato atteso:

```
== 2. Cartelle nella radice (attese: bin boot dev etc home include lib mnt proc root run share sys tmp var)
bin boot dev etc home include lib mnt proc root run share sys tmp var
== 3. Percorsi vietati nella libc (atteso: nessuna riga)
   allocatore: mimalloc (c'è anche musl-mallocng)
== 4. Programma di prova compilato con il clang di cbuild
== 5. Esecuzione nella radice (attese tre righe, l'ultima 'libsaluto.so trovata in /lib')
ciao da Nonux
_CS_PATH=/bin _PATH_DEFPATH=/bin
libsaluto.so trovata in /lib
	/lib/ld-musl-x86_64.so.1 (0x...)
	libsaluto.so => /lib/libsaluto.so (0x...)
	libc.so => /lib/ld-musl-x86_64.so.1 (0x...)
== Tutto a posto.
```

La riga che conta di più è `allocatore: mimalloc`: è quella che nel cloud non
si è potuta ottenere. Se compare, **scrivimelo nel thread**: il pacchetto
musl definitivo è fatto e si passa a LLVM.

## Se qualcosa non va

Copia nel thread l'ultima ventina di righe del comando che è fallito. Per
copiare testo dal terminale di Debian selezionalo trascinando con il mouse e
premi `Ctrl` + `C`. Se l'output è troppo lungo, rilancia
aggiungendo in fondo `2>&1 | tail -40`, per esempio:

```
CBUILD_TARGET_PREFIX=/ ./cbuild -r packages-nonux pkg main/musl 2>&1 | tail -40
```

Per rifare da capo una sola build: `./cbuild -r packages-nonux clean`, dalla
cartella `cports`.

Problemi noti di WSL:

- **`bwrap: No permissions to create new namespace`** oppure **`setting up
  uid map: Permission denied`**: i namespace utente non sono disponibili.
  Succede su Ubuntu o se Debian gira in WSL 1 (passo 4, `wsl -l -v`).
- **La build si ferma con `Killed`**: memoria finita. Controlla il passo 6.
- **Errori di permessi strani o build lentissime**: probabilmente stai
  lavorando sotto `/mnt/c`. Il comando `pwd` deve rispondere
  `/home/<nome>/...`.

## Per le prossime volte

Ogni volta che riapri Debian, per aggiornare il repository:

```
cd ~/-Nonux
git pull --recurse-submodules
```

Non serve ripetere i passi 1–11: l'ambiente di build resta in
`~/-Nonux/cports/bldroot`.
