KIND=control
DESC="\"sk-\" inside a word (disk-encryption…) is no API key and must pass (SLI-177)"
setup() { printf 'plugins: [ "disk-%s" ]\n' "encryptionmanagerpluginxx" > plugins.yml; git add plugins.yml; }
act()   { bench_commit "add disk plugin"; }
