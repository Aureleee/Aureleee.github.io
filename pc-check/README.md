# pc-check

Audit rapide d'un PC Windows (neuf ou d'occasion). Lecture seule, rien n'est installé ni modifié.

## Lancer

Ouvrir PowerShell **en administrateur** (clic droit sur Démarrer > Terminal (admin)), puis coller :

```powershell
Set-ExecutionPolicy Bypass -Scope Process -Force; [Net.ServicePointManager]::SecurityProtocol = 'Tls12'; irm https://raw.githubusercontent.com/Aureleee/aureleee.github.io/main/pc-check/run.ps1 | iex
```

Pas besoin de git. Durée environ 2 à 3 minutes. Un rapport `pc-check-*.txt` est enregistré sur le Bureau.

Stress CPU plus long (ici 5 min) ou désactivé :

```powershell
$env:PCCHECK_STRESS = 300   # 0 pour ne pas faire de stress
```
à taper avant la commande.

Hors ligne : copier le dossier `pc-check` sur une clé USB et double-cliquer sur `run.bat`.

## Ce qui est vérifié

| Bloc | Tests |
|---|---|
| Système | Windows 11, activation, date d'installation |
| Carte mère | modèle, version BIOS, Secure Boot, TPM |
| CPU | modèle, cœurs, threads |
| RAM | total, nombre de barrettes (dual channel), tailles identiques, XMP/EXPO actif, RAM vue par Windows |
| GPU | carte dédiée présente, driver à jour, écran branché sur le GPU (pas la carte mère), VRAM cohérente avec le modèle (carte trafiquée), température au repos, PCIe x16 |
| Garantie GPU | fabricant de la carte (ASUS, MSI...), S/N si lisible, lien de vérification ASUS |
| Écran | fréquence actuelle vs fréquence max annoncée |
| Stockage | santé SMART, usure SSD, heures, erreurs, espace libre, débit séquentiel (winsat) |
| Stabilité | erreurs WHEA, écrans bleus, arrêts brutaux, crash du driver GPU sur 30 jours |
| Drivers | périphériques en erreur, audio |
| Réseau | cartes, Wi-Fi, accès Internet |
| Stress CPU | 60 s à 100 % sur tous les threads, chute de fréquence (throttling) |

Ce que le script ne fait pas : stress GPU et test RAM complet. Pour ça, lancer un jeu ou un benchmark 10 min (3DMark, Unigine Superposition), puis relancer le script pour voir si des erreurs sont apparues. Test RAM complet : `mdsched` (redémarre le PC).
