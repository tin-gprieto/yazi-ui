# Yazi-UI

A file manager window for development projects, built on [yazi](https://github.com/sxyazi/yazi).
It adds browser-style tabs, a split view, a panel with the project's tasks (Python, Node,
Docker, make), git marks and commits, an action search, ten color themes, and a button that
updates yazi. yazi itself is not modified. The interface is in Spanish.

## Requirements

- Linux on x86_64 or aarch64, with a graphical session (Fedora and Ubuntu)
- `curl`, `jq`, `sha256sum`, `unzip`, `tar`, `xz`, `git`, `file`
- Access to github.com to install and update

```sh
sudo dnf install curl jq coreutils unzip tar xz git file        # Fedora
sudo apt install curl jq coreutils unzip tar xz-utils git file  # Ubuntu
```

Optional: `zip` to compress; `ffmpeg`, `7z`, `pdftoppm` and `magick` for video, archive, PDF and image previews;
`python3`, `node`, `docker` and `make` to run your projects' tasks; the JetBrains Mono font.

## Install

```sh
./install.sh
```

Run it as your own user, **without `sudo`** (the script refuses): everything goes in your home folder.
If `yazi-ui` is not found afterwards, log out and back in so `~/.local/bin` joins your `PATH`.
It downloads the latest [yazi](https://github.com/sxyazi/yazi),
[kitty](https://github.com/kovidgoyal/kitty) (the window yazi-ui runs in) and
[fzf](https://github.com/junegunn/fzf) (the action search and the folder field) from their GitHub releases, and
checks each against the SHA-256 GitHub publishes.

| What | Where |
|---|---|
| Programs | `~/.local/share/yazi-ui/` |
| Commands `yazi-ui`, `yazi-ui-update`, `yazi`, `ya` | `~/.local/bin/` |
| Configuration | `~/.config/yazi-ui/` |
| Application menu entry and icon | `~/.local/share/applications/`, `~/.local/share/icons/` |

Your own yazi and kitty configuration is not touched, and an existing `yazi` in
`~/.local/bin` is left alone. Run `./install.sh` again to apply changes from this repository;
your `yazi-ui.conf` is kept.

## Use

Open **yazi-ui** from the application menu, or:

```sh
yazi-ui ~/projects/my-app
yazi-ui --here .          # inside the current terminal, without image previews unless it supports them
```

| Key | Action |
|---|---|
| `Space` | Search files, tasks and commands |
| `↑` `↓` `←` `→` | Move, go to the parent folder, enter |
| `Ctrl+Space` | Mark a file |
| `Ctrl+T` `Ctrl+W` `Ctrl+←` `Ctrl+→` | Open, close and switch tabs |
| `\|` then `Tab` | Split the view, switch panes |
| `E` `e` `R` | Pick a task, run the highlighted file, repeat the last task |
| `t` or `T` | Open the terminal in the current folder |
| `F4` | Show or hide the terminal |
| Right click, `Alt+M`, `Shift+F10` | Context menu of a file or folder |
| `Ctrl+C` `Ctrl+X` `Ctrl+V` | Copy, cut, paste |
| `Ctrl+M` | Move to a folder (**Mover a…**) |
| `r` `Delete` `Alt+Enter` | Rename, move to trash, properties |
| `i` `C` | Include in the commit, commit |
| `Alt+L` `Alt+P` | git pull, git push |
| `F2` `F3` `F5` | Configuration menu, themes, update yazi |

Tabs, the buttons on the tab bar, the footer hints and the tasks in the panel can be clicked.
The panel needs 110 columns or more.

## Context menu

Right-click a file or folder. **Abrir** (and **Abrir con**, for files, with the applications
registered for its type), cut, copy, paste, move to, copy to, rename, compress (`.zip`,
`.tar.gz`, `.tar.xz`, `.7z`), move to trash and properties. On a marked file the menu applies
to everything marked. **Agregar a favoritos** keeps a shortcut to
what you clicked (see below). Moving, copying and compressing never overwrite. Close it with `Esc` or
by clicking outside.

**Mover a…** and **Copiar a…** ask for the folder in a field that lists matching folders
underneath, starting at the current one. `↑` `↓` highlight one, `Tab` puts it in the field (and
lists what is inside), `Enter` confirms and `Esc` cancels. A half-typed name takes the
highlighted folder.

The option under the mouse is highlighted only if `~/.config/yazi-ui/yazi.toml` has this
(new installs do; `install.sh` does not change an existing file):

```toml
[mgr]
mouse_events = [ "click", "scroll", "drag", "move" ]
```

## Favorites

**★ Favoritos**, at the top of the side panel, unfolds your shortcuts to files and folders;
click it again to hide them. Click a name to open the folder or highlight the file, and `×` to
remove it. They are kept in `~/.config/yazi-ui/favoritos`, one path per line. A favorite that
is renamed or moved has to be added again.

## Git panel

The side panel has one tab for git and one for each environment found (Python, Node, Docker,
make); the tabs share its full width. Click a tab to see it. Only the project's own folder is
read: enter a subfolder that has its own project files to see theirs.

In a git repository the **Git** tab shows the branch, **Incluir todo** (add all), the changed
files (green: new, yellow: modified, red: deleted), and below them **Commit**, **Pull** and
**Push** (only when there are commits to push). Click a box to add or remove a file from the
commit, or a name to see its diff. The diff takes the place of the file preview, also when you
just highlight a changed file in the list (not in split view). Use the mouse wheel to scroll. The panel needs 110 columns or more.

## Terminal

Project tasks, git commit, diff and push, and updates run in a terminal at the bottom of the
window. Show or hide it with the **Terminal** button at the bottom left or with `F4`; hiding it
does not stop what is running. `T` opens it in the folder you are viewing (or moves it there if
it is idle). Click a pane to type in it, and type `exit` to close the terminal. When you `cd` in it, the file
list follows, and the git panel refreshes after each command (zsh and bash).

With `yazi-ui --here` there is no integrated terminal: commands take over the whole screen.

## Settings

**Configuración** (or `F2`) opens a menu to choose the color theme and change each shortcut.

## Update yazi

Click **Actualizar yazi** (or press `F5`). The button shows the new version number when one is
available. yazi-ui shows both versions, asks for confirmation, downloads and verifies the
release, and keeps the previous one. Close and reopen yazi-ui afterwards.

```sh
yazi-ui-update              # same as the button
yazi-ui-update --rollback   # return to the previous version
```

A future yazi release could change its plugin interface and break the extension; rollback is
the way out. kitty and fzf are not updated by the button; run `./install.sh` for that.

## Uninstall

```sh
./install.sh --uninstall
```

It keeps `~/.config/yazi-ui/`.

## Credits

Theme colors come from the original VS Code themes; see `config/flavors/LICENCIAS.txt`.
