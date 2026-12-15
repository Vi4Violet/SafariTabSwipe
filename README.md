# SafariTabSwipe

**Switch Safari tabs with trackpad swipes on macOS.**
**Changez d'onglet dans Safari en balayant le trackpad sur macOS.**

[English](#english) · [Français](#français)

---

## English

SafariTabSwipe is a small, free, open-source menu bar app for macOS. It lets you move between Safari tabs with multi-finger trackpad gestures.

### Features

- **3 fingers: tab by tab.** One swipe moves one tab. Optionally, swipe back the other way without lifting your fingers to return to the starting tab.
- **4 fingers: tab scrolling.** Tabs scroll smoothly as you slide, at an adjustable speed (1–100%), with optional acceleration.
- **Preview (4 fingers).** Scroll through your tabs to take a look, then lift your fingers: Safari goes back to the exact tab you started from.
- Each gesture can be turned on or off on its own.
- Choose which direction means “next tab”.
- Haptic feedback on each tab change.
- Settings window, menu bar shortcuts, optional Dock icon, open at login.
- Built-in diagnostics that show what happens on each gesture.
- English and French interface (English by default).

### Requirements

- macOS 13 Ventura or later
- A Mac with a built-in trackpad or a Magic Trackpad
- Apple's Command Line Tools (free, installed in step 1 below)

### Installation

The app is built from source on your Mac. It takes about a minute.

**1. Install Apple's Command Line Tools** (skip if already installed):

```bash
xcode-select --install
```

**2. Download and build:**

```bash
git clone https://github.com/<your-username>/SafariTabSwipe.git
cd SafariTabSwipe
chmod +x build.sh
./build.sh --install
```

No git? Click **Code → Download ZIP** on this page, unzip it, open Terminal in the folder, and run the last two commands.

The script compiles the app, signs it, copies it to `/Applications` and launches it. A hand icon appears in the menu bar.

**3. Allow Accessibility access.** macOS asks for it on first launch. Go to **System Settings → Privacy & Security → Accessibility** and turn on **SafariTabSwipe**. Then quit the app (menu bar icon → Quit) and open it again.

**4. Free up the 4-finger swipe.** In **System Settings → Trackpad → More Gestures**, turn off **Swipe between full-screen apps**. Otherwise macOS also reacts to the 4-finger swipe. If it was set to 3 fingers, it will conflict with the 3-finger gesture too.

**5. Allow SafariTabSwipe to control Safari** (for Preview). The first time you use Preview, macOS asks for permission. Click **OK**. Without it, the app returns to the starting tab by counting, which is less reliable.

#### Keychain prompt during the build

To keep the Accessibility permission between updates, `build.sh` creates a local, self-signed code-signing certificate named **“SafariTabSwipe Local”** in your login keychain the first time it runs. When macOS asks whether `codesign` may use it, enter your Mac password and click **Always Allow**. The certificate is only used to sign this app on your Mac. You can delete it anytime in Keychain Access.

### Usage

Open the settings from the menu bar icon → **Settings…** (⌘,), or by opening the app again from Applications.

| Gesture | Action |
|---|---|
| 3-finger swipe | Next / previous tab (one per swipe) |
| 3-finger swipe, then back the other way | Return to the starting tab (optional) |
| 4-finger slide | Scroll through tabs |
| 4-finger slide with Preview on, then lift | Back to the starting tab |

### Updating

```bash
cd SafariTabSwipe
git pull
./build.sh --install
```

### Troubleshooting

- **Nothing happens when I swipe.** Open the settings and look at **Diagnostics** while you swipe in Safari. It tells you whether the gesture was detected, whether Safari was in front, and whether Accessibility is missing.
- **“Accessibility not allowed” although it's turned on.** Reset the permission, then allow it again:
  ```bash
  tccutil reset Accessibility com.local.safaritabswipe
  ```
- **I don't see the menu bar icon.** On MacBooks with a notch, extra icons can hide behind it. Quit a few other menu bar apps, or turn on **Show icon in the Dock** in the settings.
- **Gestures stop working after sleep.** Settings → **Detect again**. The app normally does this on wake.

### Uninstall

```bash
pkill -x SafariTabSwipe
rm -rf /Applications/SafariTabSwipe.app
defaults delete com.local.safaritabswipe
tccutil reset Accessibility com.local.safaritabswipe
```

You can also delete the “SafariTabSwipe Local” certificate in Keychain Access.

### How it works

SafariTabSwipe reads raw trackpad touches through Apple's private `MultitouchSupport` framework, the same approach used by tools like BetterTouchTool and MiddleClick. When Safari is in front, it sends Ctrl+Tab or Ctrl+Shift+Tab. For Preview, it uses AppleScript to read Safari's current tab and return to it.

**Limitations:**

- Because it uses a private framework, it can't be distributed on the Mac App Store, and a future macOS update could break it.
- It isn't notarized, which is why you build it yourself.
- The app has no network access and collects no data.

### License

MIT. See [LICENSE](LICENSE).

SafariTabSwipe is not affiliated with or endorsed by Apple. Safari and macOS are trademarks of Apple Inc.

---

## Français

SafariTabSwipe est une petite app gratuite et open source qui vit dans la barre des menus de macOS. Elle permet de passer d'un onglet Safari à l'autre avec des gestes à plusieurs doigts sur le trackpad.

### Fonctionnalités

- **3 doigts : onglet par onglet.** Un balayage change un onglet. En option, balaie dans l'autre sens sans lever les doigts pour revenir à l'onglet de départ.
- **4 doigts : défilement des onglets.** Les onglets défilent en douceur au rythme de tes doigts, avec une vitesse réglable (1 à 100 %) et une accélération optionnelle.
- **Aperçu (4 doigts).** Fais défiler tes onglets pour jeter un œil, puis lève les doigts : Safari revient exactement à l'onglet de départ.
- Chaque geste peut être activé ou désactivé séparément.
- Choix du sens du balayage pour « onglet suivant ».
- Retour haptique à chaque changement d'onglet.
- Fenêtre de réglages, raccourcis dans la barre des menus, icône dans le Dock en option, ouverture au démarrage.
- Diagnostic intégré qui montre ce qui se passe à chaque geste.
- Interface en anglais et en français (anglais par défaut).

### Configuration requise

- macOS 13 Ventura ou plus récent
- Un Mac avec trackpad intégré ou un Magic Trackpad
- Les outils de ligne de commande d'Apple (gratuits, installés à l'étape 1)

### Installation

L'app se compile sur ton Mac à partir du code source. Ça prend environ une minute.

**1. Installe les outils de ligne de commande d'Apple** (à passer s'ils sont déjà installés) :

```bash
xcode-select --install
```

**2. Télécharge et compile :**

```bash
git clone https://github.com/<your-username>/SafariTabSwipe.git
cd SafariTabSwipe
chmod +x build.sh
./build.sh --install
```

Pas de git ? Clique sur **Code → Download ZIP** sur cette page, décompresse le fichier, ouvre le Terminal dans le dossier et lance les deux dernières commandes.

Le script compile l'app, la signe, la copie dans `/Applications` et la lance. Une icône de main apparaît dans la barre des menus.

**3. Autorise l'accès Accessibilité.** macOS le demande au premier lancement. Va dans **Réglages Système → Confidentialité et sécurité → Accessibilité** et active **SafariTabSwipe**. Quitte ensuite l'app (icône de la barre des menus → Quitter) et rouvre-la.

**4. Libère le balayage à 4 doigts.** Dans **Réglages Système → Trackpad → Autres gestes**, décoche **Balayer entre les apps en plein écran**. Sinon, macOS réagit aussi au balayage à 4 doigts. S'il était réglé sur 3 doigts, il entrerait aussi en conflit avec le geste à 3 doigts.

**5. Autorise SafariTabSwipe à contrôler Safari** (pour l'aperçu). À la première utilisation de l'aperçu, macOS demande l'autorisation. Clique sur **OK**. Sans elle, l'app revient à l'onglet de départ en comptant les onglets, ce qui est moins fiable.

#### Demande du trousseau pendant la compilation

Pour garder l'autorisation Accessibilité d'une mise à jour à l'autre, `build.sh` crée au premier lancement un certificat de signature local et auto-signé, nommé **« SafariTabSwipe Local »**, dans ton trousseau de session. Quand macOS demande si `codesign` peut l'utiliser, tape le mot de passe de ton Mac et clique sur **Toujours autoriser**. Ce certificat sert uniquement à signer cette app sur ton Mac. Tu peux le supprimer à tout moment dans Trousseaux d'accès.

### Utilisation

Ouvre les réglages depuis l'icône de la barre des menus → **Réglages…** (⌘,), ou en rouvrant l'app depuis Applications.

| Geste | Action |
|---|---|
| Balayage à 3 doigts | Onglet suivant / précédent (un par balayage) |
| Balayage à 3 doigts, puis retour dans l'autre sens | Retour à l'onglet de départ (optionnel) |
| Glissement à 4 doigts | Défilement des onglets |
| Glissement à 4 doigts avec l'aperçu activé, puis lever les doigts | Retour à l'onglet de départ |

### Mise à jour

```bash
cd SafariTabSwipe
git pull
./build.sh --install
```

### Dépannage

- **Rien ne se passe quand je balaie.** Ouvre les réglages et regarde la section **Diagnostic** pendant que tu balaies dans Safari. Elle indique si le geste a été détecté, si Safari était au premier plan et si l'accès Accessibilité manque.
- **« Accessibilité non autorisée » alors qu'elle est activée.** Réinitialise l'autorisation, puis donne-la à nouveau :
  ```bash
  tccutil reset Accessibility com.local.safaritabswipe
  ```
- **Je ne vois pas l'icône dans la barre des menus.** Sur les MacBook avec encoche, les icônes en trop se cachent derrière. Quitte quelques autres apps de la barre des menus, ou active **Afficher l'icône dans le Dock** dans les réglages.
- **Les gestes ne marchent plus après la veille.** Réglages → **Redétecter**. L'app le fait normalement toute seule au réveil.

### Désinstallation

```bash
pkill -x SafariTabSwipe
rm -rf /Applications/SafariTabSwipe.app
defaults delete com.local.safaritabswipe
tccutil reset Accessibility com.local.safaritabswipe
```

Tu peux aussi supprimer le certificat « SafariTabSwipe Local » dans Trousseaux d'accès.

### Fonctionnement

SafariTabSwipe lit les contacts bruts du trackpad avec le framework privé `MultitouchSupport` d'Apple, comme le font BetterTouchTool ou MiddleClick. Quand Safari est au premier plan, l'app envoie Ctrl+Tab ou Ctrl+Maj+Tab. Pour l'aperçu, elle utilise AppleScript pour lire l'onglet actif de Safari et y revenir.

**Limites :**

- L'app utilise un framework privé. Elle ne peut donc pas être publiée sur le Mac App Store, et une future mise à jour de macOS pourrait la casser.
- Elle n'est pas notarisée par Apple, c'est pour ça qu'on la compile soi-même.
- L'app n'accède pas au réseau et ne collecte aucune donnée.

### Licence

MIT. Voir [LICENSE](LICENSE).

SafariTabSwipe n'est ni affilié à Apple ni approuvé par Apple. Safari et macOS sont des marques d'Apple Inc.
