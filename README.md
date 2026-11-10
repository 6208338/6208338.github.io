# ikonstas70.github.io

[![site-check](https://github.com/ikonstas70/ikonstas70.github.io/actions/workflows/site-check.yml/badge.svg)](https://github.com/ikonstas70/ikonstas70.github.io/actions/workflows/site-check.yml)

Source of [ikonstas70.github.io](https://ikonstas70.github.io/): IT audit and security engineering notes by Ioannis Konstas, covering Active Directory and VMware vSphere audit guides, vSphere 7, 8 and 9 control baselines, DMARC and email security, and network engineering.

## Automated checks

Every change runs `tools/check_links.py`, which verifies, across every published page:

- every internal link, image, video, script and stylesheet resolves to a file in this repository;
- every page has a title, a meta description and exactly one main heading.

The audit scripts behind the articles are maintained, tested and released in [audit-scripts](https://github.com/ikonstas70/audit-scripts).

## License

Articles, videos, narration, images and diagrams: (c) 2026 Ioannis Konstas, all rights reserved. Code samples: MIT License. See [/license](https://ikonstas70.github.io/license).
