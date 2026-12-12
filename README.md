# Lacanau Surf : cadran Garmin (V2, usage perso)

Cadran conçu sur Forerunner 55 (208×208) et publié pour 123 montres Garmin compatibles (écrans ronds, carrés, AMOLED ; Instinct/Descent G1 monochromes exclus). Toutes les données viennent de
**lacanausurfinfo.com** : le report du prévisionniste local et les prévisions 7 jours LSI/FSI.

![Cadran annoté, zone par zone](docs/cadran-annote.png)

## Ce qu'affiche le cadran

Trois zones, de haut en bas : **cadran classique**, **aujourd'hui**, **semaine**.

| Zone | Ligne | Contenu |
|---|---|---|
| Cadran | Haut | Jour + date, batterie, pas (masqués si la place manque) |
| Cadran | Heure | 24 h ou 12 h selon le réglage de la montre |
| Aujourd'hui | Vagues | Taille du **dernier report** LSI. Couleur = note : orange médiocre, vert bon, cyan très bon. Gris = report ancien (d'hier ou de plus de 4 h), avec sa date. L'heure du report est à droite |
| Aujourd'hui | Vent / eau | Flèche dans le sens où souffle le vent, direction + force. **Vert = offshore** (secteur E), orange = onshore (secteur O), blanc = side. Température de l'eau en bleu |
| Aujourd'hui | Houle / note | Houle principale (direction + période), 2e houle si la place le permet, **note des conditions** du report sur 5 |
| Aujourd'hui | Texte défilant | Les textes du surf report en continu : résumé, niveau conseillé, plan d'eau, commentaire, **meilleur spot**, conseil, évolution. Fluide poignet levé, puis un pas par seconde en veille |
| Semaine | Histogramme | Taille max (8h-17h) pour les 7 jours. Couleur = note. Barre de gauche = aujourd'hui, échelle à gauche. Lettres des jours dessous, aujourd'hui en blanc |
| Semaine | **Indice de confiance** | **Jauge de 5 points sous chaque jour** : nombre de points allumés = indice de confiance LSI/FSI (1 à 5, moyenne des créneaux 8h-17h). Blanc = 4-5, jaune = 3, orange = 1-2. Barre creuse en plus quand la confiance est ≤ 2 |

## Architecture

```
lacanausurfinfo.com ──(toutes les 15 min, 6h-22h)──► Cloudflare Worker (backend/) ──► JSON ~1 Ko
Montre (service en arrière-plan, toutes les 30 min, via le Bluetooth du téléphone) ──► GET /lacanau.json
```

La montre ne peut pas lire le HTML du site : sa mémoire est trop petite. Le Worker extrait les données et
garde la dernière version valide si le site change de format.

---

## 1. Déployer le backend (Cloudflare, gratuit, environ 10 min)

Prérequis : Node 18+ et un compte Cloudflare gratuit.

```bash
cd backend
npm install
npm test                                   # teste l'extraction sur des pages réelles
npx wrangler login
npx wrangler kv namespace create SURF      # copie l'"id" affiché dans wrangler.toml
npx wrangler deploy                        # affiche l'URL : https://lacanau-surf.<ton-compte>.workers.dev
```

Vérifie dans un navigateur : `https://lacanau-surf.<ton-compte>.workers.dev/lacanau.json`.

> **Déjà fait sur cette machine (05/12/2026).** Le Worker est déployé, le namespace KV `SURF` est créé et
> son id reporté dans `wrangler.toml`. L'URL effective est enregistrée dans
> `watchface/resources/settings/properties.xml` (propriété `DataUrl`). Rappel : un sous-domaine
> `workers.dev` est public — voir « Respect du site » en bas de page avant de le diffuser.

## 2. Compiler le cadran

### Voie rapide (scripts PowerShell, Windows)

```powershell
.\install-toolchain.ps1     # SDK Connect IQ + SDK Manager + Node, verifies par SHA256, idempotent
.\launch-sdkmanager.ps1     # ouvre le SDK Manager (fixe le repertoire de travail, sinon il meurt au lancement)
.\build.ps1 -Install        # compile pour fr55 et copie le .prg sur la montre branchee
```

`build.ps1` accepte aussi `-Device <id>` pour une autre montre et `-DataUrl <url>` pour écrire la propriété
avant de compiler ; sans `-Install` il compile seulement. Il refuse de compiler tant que `DataUrl` contient
`REMPLACER`, pour ne pas produire un `.prg` qui afficherait `URL a configurer`.

Le device **Forerunner 55** est le seul élément qui exige une connexion à un compte Garmin : les paquets
d'appareils ne sont distribués que par le SDK Manager, jamais avec le SDK lui-même. Dans l'onglet *Devices*
il est sous **API level 3.4** ; clique la flèche de téléchargement **sur la ligne Forerunner 55**, et non sur
celle du niveau d'API, qui embarquerait les 23 appareils du groupe.

### Voie VS Code

1. Installe **VS Code** et l'extension **Monkey C** (Garmin).
2. Installe le **Connect IQ SDK Manager** (developer.garmin.com/connect-iq/sdk). Connecte-toi, puis télécharge le
   dernier SDK et le device **Forerunner 55**.
3. Dans VS Code : `Ctrl+Shift+P` → **Monkey C: Generate a Developer Key** (une seule fois).
   Une clé est déjà présente ici : `%USERPROFILE%\.Garmin\developer_key.der` (RSA 4096, PKCS#8 DER).
4. Vérifie `DataUrl` dans `watchface/resources/settings/properties.xml`. Tu peux aussi y
   changer l'unité du vent (`WindUnit` : 0 = Beaufort, 1 = nœuds) et la fréquence (`RefreshMin`).
5. Ouvre le dossier `watchface/` dans VS Code.
   - Test : `Ctrl+Shift+P` → **Monkey C: Run** → choisis `fr55`. Dans le simulateur, déclenche le
     téléchargement avec *Simulation → Background Events → Temporal Event*.
   - Montre : **Monkey C: Build for Device** → `fr55` → produit un fichier `.prg`.

> La liste des montres est dans `manifest.xml`. Si le SDK refuse un modèle que tu n'as pas téléchargé,
> retire-le de la liste ou installe-le dans le SDK Manager.

### Compatibilité SDK 9.3.0

Le vérificateur de types du SDK 9.3.0 est plus strict que celui d'origine. Deux annotations ont été ajoutées
au source, **sans aucun changement de comportement** :

| Fichier | Changement | Pourquoi |
|---|---|---|
| `LacanauService.mc` | `data` typé `Null or ByteArray or Dictionary or String or PersistedContent.Iterator` dans `onReceive` | La signature ne correspondait pas à celle attendue par `makeWebRequest`. Vraie correction |
| `LacanauView.mc` | `var segs = [] as Array<Array>;` | Sans type, le vérificateur déduit un tableau de longueur zéro et refuse l'index `segs[1]`, pourtant protégé par `segs.size() > 1` |

Compiler avec `-l 0` (vérificateur désactivé) ferait aussi passer le build, mais masquerait la première, qui
est un défaut réel.

Avertissements restants, sans gravité : les ids du manifeste correspondant aux montres non téléchargées dans
le SDK Manager, l'icône de lanceur 40×40 redimensionnée en 35×35 pour la FR55, et les « Cannot determine if
container access » sur les accès aux dictionnaires.

## 3. Installer sur la montre sans passer par le Store (sideload)

1. Branche la Forerunner 55 en USB. Elle apparaît comme un disque `GARMIN`. Sur Mac, si elle n'apparaît
   pas, utilise OpenMTP.
2. Copie le `.prg` dans **`GARMIN/APPS/`**.
3. Débranche la montre, puis sélectionne le cadran : depuis le cadran, appui long sur **UP** →
   **Cadran de montre** → *Lacanau Surf*.
4. Pour le désinstaller, supprime le `.prg` de `GARMIN/APPS/`.

**Limites du sideload :**

- Les **réglages ne sont pas modifiables depuis l'app Garmin Connect** : c'est réservé aux apps du Store.
  Pour changer l'URL, l'unité ou la fréquence, modifie `properties.xml` puis recompile et recopie.
  Autre option : publier l'app en **« beta »** sur le Store. Elle reste privée, visible de toi seul, et les
  réglages deviennent accessibles depuis le téléphone.
- Les données arrivent par le **Bluetooth du téléphone** (Garmin Connect doit tourner). Sans téléphone,
  le cadran garde les dernières données et les grise après 4 h.
- Le premier téléchargement peut prendre quelques minutes après l'installation.

## Messages possibles sur le cadran

| Message | Cause |
|---|---|
| `URL a configurer` | `DataUrl` contient encore `REMPLACER` |
| `Telephone deconnecte` | Pas de liaison Bluetooth |
| `Erreur 404 / 502…` | Le Worker ne répond pas correctement : ouvre l'URL dans un navigateur |
| `En attente des donnees` | Aucun téléchargement n'a encore eu lieu |

## Hypothèses à vérifier à l'usage

- **Échelle des notes** : le report LSI utilise des icônes `surf_qualite/01..`, la prévision FSI des icônes
  `note-*.png`. Seules `02` et `note-good` (« bon surf ») étaient visibles le jour de l'analyse.
  Le classement médiocre / bon / très bon des autres valeurs est déduit. Corrige `qualityFromFsiIcon`
  et `parseReport` dans `backend/src/parse.js` si tu vois des couleurs incohérentes.
- **Offshore** : la plage est considérée comme orientée plein ouest (vent NE à SE = offshore).

## Respect du site

Les mentions légales de LSI interdisent la réutilisation automatisée des données sans autorisation. Ce projet
est prévu pour **ton usage perso** : 2 pages lues toutes les 15 min en journée, avec un User-Agent explicite.
Avant tout partage ou publication, demande leur accord (contact : page /contact du site).
