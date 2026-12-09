# Sources for the module map (ARCHITECTURE.md template)

The template `templates/architecture.md` is written in our own words. Two ideas in it come from outside:

- **Deep modules** (a small interface with a lot of behavior behind it): John Ousterhout, *A Philosophy of Software
  Design*.
- **The deletion test** (a module that only passes calls through adds nothing: imagine deleting it; if nothing gets
  harder, merge it), and tests at the interface: Matt Pocock's skill `codebase-design` in
  https://github.com/mattpocock/skills, MIT License. We took the ideas, not the text.

MIT License notice for https://github.com/mattpocock/skills: Copyright (c) Matt Pocock. Permission is hereby granted,
free of charge, to any person obtaining a copy of this software and associated documentation files, to deal in the
software without restriction, subject to including the copyright notice and permission notice in all copies or
substantial portions. The full license text is in that repository's LICENSE file.
