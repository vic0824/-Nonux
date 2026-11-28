# Fase 1 — `musl` e `base-files` senza `/usr`

Primo obiettivo della fase 1 (`fase-0-chiusura.md`, prossimi passi, punto 2):
`base-files` e `musl` con il layout nuovo, e un "hello world" compilato e
avviato in una radice senza `/usr`. 28 novembre 2026.

**Stato:** `base-files` e `musl` si compilano con cbuild e si installano con
apk in una radice vuota; un programma compilato con il clang di cbuild gira lì
dentro. La build di musl è stata fatta senza mimalloc (vedi sotto), quindi il
pacchetto definitivo è ancora da costruire.

## Modifiche a cports

Sul branch `nonux` del fork. Con `CBUILD_TARGET_PREFIX` non impostato la build
resta identica a quella di Chimera.

- **Patch solo per Nonux.** cbuild applica anche le patch della cartella
  `patches-nonux/` del template, dopo quelle di Chimera, ma solo con il
  prefisso `/`. Serve per le correzioni ai sorgenti che non si possono
  applicare a una Chimera normale, e che la fase 3 renderà frequenti.
- **`musl`.** Il prefisso non è più scritto nel template ma viene da cbuild,
  come per gli altri pacchetti autotools. Senza `/usr` il loader e `libc.so`
  stanno entrambi in `/lib`, quindi il symlink temporaneo `lib → usr/lib` che
  Chimera crea durante l'installazione non serve.
- **Patch `musl/patches-nonux/0001-percorsi-senza-usr.patch`.** Toglie `/usr`,
  `/sbin`, `/var/run` e `/var/tmp` dai percorsi scritti nel codice di musl:

  | Punto | Prima | Dopo |
  |-------|-------|------|
  | Ricerca delle librerie del loader | `/lib:/usr/local/lib:/usr/lib` | `/lib` |
  | `PATH` predefinito di `execvp` | `/usr/local/bin:/bin:/usr/bin` | `/bin` |
  | `confstr(_CS_PATH)` | `/bin:/usr/bin` | `/bin` |
  | Fusi orari | `/usr/share/zoneinfo`, `/share/zoneinfo`, `/etc/zoneinfo` | `/share/zoneinfo` |
  | Locale di musl-locales (patch di Chimera) | `/usr/share/i18n/locales/musl` | `/share/i18n/locales/musl` |
  | Socket di nscd | `/var/run/nscd/socket` | `/run/nscd/socket` |
  | `<paths.h>` | `/usr/...`, `/sbin`, `/var/run/`, `/var/tmp/` | `/bin`, `/share/man`, `/run/`, `/tmp/` |

- **`base-files`.** Con il prefisso `/` il template usa una funzione separata,
  così la parte di Chimera resta intatta e non crea conflitti alle
  sincronizzazioni. La radice contiene solo le cartelle di `hier.md`. Non
  vengono creati `/usr`, `/media`, `/sbin`, `/lib64` né i symlink
  `/var/run`, `/var/lock` e `/var/tmp`. I file condivisi con Chimera
  (`tmpfiles`, `passwd`, `profile`) vengono tradotti durante la build invece
  di essere copiati, perché una copia divergerebbe a ogni sincronizzazione.
  Solo `profile.path`, che filtra il `PATH`, è scritto da capo: con una sola
  cartella per gli eseguibili la sua logica si riduce a garantire `/bin`.
- **`cbuild.util.layout`.** I template possono importare solo moduli di
  `cbuild.util`, quindi il layout è esposto anche lì.
- **`profile.d` in `/etc`** (H-8 in `decisioni.md`). Si aggiunge alle
  cartelle che cbuild sposta da `/usr/lib` a `/etc`, per lo stesso motivo di
  D-18.

## Prova con cbuild

Ambiente: bldroot Chimera standard (`cbuild binary-bootstrap`), x86_64, utente
non root, `CBUILD_TARGET_PREFIX=/`.

1. **`base-files`**: si compila. Senza `CBUILD_TARGET_PREFIX` l'elenco dei
   file è identico a quello del template di Chimera (58 voci).
2. **`musl` 1.2.6**: si compila e la nostra patch si applica dopo quelle di
   Chimera. Il sorgente di mimalloc sta su GitHub, e il proxy di questo
   ambiente blocca i download dai repository fuori dal progetto. Per la prova
   il template è stato modificato solo in locale: allocatore `mallocng` di
   musl invece di mimalloc, e messe da parte le due patch di Chimera che
   toccano mimalloc. Il layout non dipende dall'allocatore.
3. **Installazione**: `apk --root <radice> --initdb add base-files musl
   musl-devel` dal repository locale. La radice contiene solo `bin boot dev etc
   home include lib mnt proc root run share sys tmp var`, senza symlink nella
   radice. In `/etc`, `/share`, `/bin` e nella `libc.so` non c'è nessun
   percorso vietato, a parte `profile.path`, che li nomina per toglierli dal
   `PATH`.
4. **Hello world**: un programma e una libreria condivisa compilati con il
   clang 23 di cbuild (`--sysroot=<radice>`), eseguiti con `chroot`:

   ```
   ciao da Nonux
   _CS_PATH=/bin _PATH_DEFPATH=/bin
   libsaluto.so trovata in /lib
   ```

   `ldd` risolve `libsaluto.so` e `libc.so` in `/lib`, `getconf PATH` dà
   `/bin`.

### Cosa è emerso

- **clang cerca gli header solo in `<sysroot>/usr/include`.** Con la radice
  Nonux non trova nemmeno `stdc-predef.h`; per la prova si è passato
  `-isystem <radice>/include`. Conferma il punto della nota tecnica (§5): il
  template di LLVM va configurato con `-DC_INCLUDE_DIRS=/include`.
- **clang di Chimera aggiunge sempre `-latomic`** (patch 0019 di Chimera,
  con `--as-needed`). Nella radice di prova non c'era, ed è bastato un
  archivio vuoto; nel sistema vero arriva con `libatomic-chimera`.
- **cbuild scarica i sorgenti con i certificati del bldroot**, non con quelli
  della macchina. Dietro un proxy che ispeziona il traffico (come l'ambiente
  cloud) i download falliscono anche dai server consentiti: va previsto se si
  automatizzano le build in CI.

## Cosa resta

1. **musl con mimalloc**, cioè il pacchetto vero, sulla macchina personale o
   con i sorgenti di mimalloc messi a mano in `sources/musl-1.2.6/`.
   Procedura per Windows con WSL2 e script di verifica: `build-wsl2.md` e
   `image/verifica-musl.sh`.
2. **clang che cerca in `/include`**: modifica al template di `llvm23`. È il
   pezzo successivo della fase 1, con LLVM in una sola versione (H-7).
3. **Lint di `base-files`.** cbuild non controlla questo pacchetto; serve un
   controllo che confronti la sua radice con `hier.toml`. È il primo pezzo di
   `tools/path-audit/`.
4. Punti di `base-files` da confermare, lasciati come in Chimera:
   `/var/mail` con il symlink `/var/spool/mail`, `/var/www`, e i symlink in
   `/etc` (`os-release`, `profile`, `protocols`, `services`) verso `/lib` e
   `/share`. Nessuno punta a un percorso vietato.
