export const installs = [
    { name: 'Arch', code: 'paru -S universe universe-desktop' },
    { name: 'Fedora', code: 'sudo dnf copr enable ilyasturki/universe && sudo dnf install universe universe-desktop' },
    { name: 'SteamOS, Bazzite', code: 'curl -fsSL https://github.com/ilyasturki/universe/releases/latest/download/install.sh | sh' },
    { name: 'NixOS', code: 'inputs.universe.url = "github:ilyasturki/universe";' },
];
