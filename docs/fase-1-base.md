# Fase 1 — `musl` e `base-files` senza `/usr`

Primo obiettivo della fase 1 (`fase-0-chiusura.md`, prossimi passi, punto 2):
`base-files` e `musl` con il layout nuovo, e un "hello world" compilato e
avviato in una radice senza `/usr`. 28 novembre 2026.

**Stato:** template e patch scritti; prova a mano di musl riuscita; build con
cbuild ancora da fare.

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
- **`profile.d` in `/etc`** (proposta H-8 in `decisioni.md`). Si aggiunge alle
  cartelle che cbuild sposta da `/usr/lib` a `/etc`, per lo stesso motivo di
  D-18.

## Prova a mano

L'ambiente cloud di questo lavoro non raggiunge `repo.chimera-linux.org`,
quindi `cbuild binary-bootstrap` non è possibile. Per non aspettare, la parte
che riguarda musl è stata provata con il compilatore della macchina:

1. musl 1.2.4 (sorgente di Ubuntu; cports usa la 1.2.6) con la patch
   `default-locpath.patch` di Chimera e la nostra, configurato con
   `--prefix=/ --syslibdir=/lib --libdir=/lib --includedir=/include`. Le due
   patch si applicano con `git apply`, come fa cbuild.
2. Un programma e una libreria condivisa di prova, compilati contro quella
   musl, con interprete `/lib/ld-musl-x86_64.so.1`.
3. Una radice che contiene solo `/bin/saluto` e `/lib` (loader, `libc.so`,
   `libsaluto.so`), avviata con `chroot`.

Risultato:

```
ciao da Nonux
_CS_PATH=/bin _PATH_DEFPATH=/bin
libsaluto.so trovata in /lib
```

Il loader trova la libreria in `/lib` senza `/etc/ld-musl-x86_64.path` e senza
`/usr`. Nella `libc.so` patchata non restano stringhe con `/usr`, `/sbin`,
`/var/run`, `/var/tmp` o `/var/lock`; senza la patch ce ne sono cinque.

## Cosa resta

1. **Build con cbuild** di `base-files` e `musl` con
   `CBUILD_TARGET_PREFIX=/`, sulla macchina personale o in un ambiente cloud
   che raggiunga `repo.chimera-linux.org`, `git.musl-libc.org`,
   `github.com` (mimalloc) e `salsa.debian.org` (file di netbase).
   Lì si verifica anche che la patch si applichi alla 1.2.6.
2. **Installazione con apk** dei due pacchetti in una radice vuota, e lo stesso
   "hello world" compilato con il clang di cbuild.
3. **Lint di `base-files`.** cbuild non controlla questo pacchetto; serve un
   controllo che confronti la sua radice con `hier.toml`. È il primo pezzo di
   `tools/path-audit/`.
4. Punti di `base-files` da confermare, lasciati come in Chimera:
   `/var/mail` con il symlink `/var/spool/mail`, `/var/www`, e i symlink in
   `/etc` (`os-release`, `profile`, `protocols`, `services`) verso `/lib` e
   `/share`. Nessuno punta a un percorso vietato.
