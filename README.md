# Vim
Credit: https://github.com/supasorn/vim/tree/master

## Install
```bash
git clone https://github.com/XezXey/vim.git ~/.vim && ~/.vim/install.sh
```

Or via curl:
```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/XezXey/vim/master/install.sh)"
```

## Common Flags
```bash
~/.vim/install.sh --extras      # also install dust, delta, lazygit, btop, nvitop
~/.vim/install.sh --user-only   # no sudo (installs into ~/.local and ~/.nvm)
~/.vim/install.sh --update      # git pull + refresh configs and plugins
~/.vim/install.sh --dry-run     # preview without changes
```

Put machine-specific shell overrides in `~/.zshrc.local` (conda is auto-detected).

## Logger
```bash
pip install "git+https://github.com/XezXey/vim.git#subdirectory=install/tools/logger"
```
