# Changelog

## [0.1.44-rc.8](https://github.com/blairham/ForeverCore/compare/v0.1.44-rc.7...v0.1.44-rc.8) (2026-12-21)


### Added

* **docker:** build upstream TrinityCore flavor images for ForeverDeploy ([#74](https://github.com/blairham/ForeverCore/issues/74)) ([0f31faf](https://github.com/blairham/ForeverCore/commit/0f31faf1ffb2ef009a1dee362cf2df1a2a15dfa1))

## [0.1.44-rc.7](https://github.com/blairham/ForeverCore/compare/v0.1.44-rc.6...v0.1.44-rc.7) (2026-12-20)


### Fixed

* **database:** a world server rides out a database outage instead of crashing ([2f604bb](https://github.com/blairham/ForeverCore/commit/2f604bbbe852339d66c7544dc4846aff1367517c))

## [0.1.44-rc.6](https://github.com/blairham/ForeverCore/compare/v0.1.44-rc.5...v0.1.44-rc.6) (2026-12-20)


### Fixed

* **world:** saved keybindings survive every loading screen, not only login ([893eb9e](https://github.com/blairham/ForeverCore/commit/893eb9e6f73c95a2874a1380e205890104e885d0))

## [0.1.44-rc.5](https://github.com/blairham/ForeverCore/compare/v0.1.44-rc.4...v0.1.44-rc.5) (2026-12-19)


### Added

* **docker:** one realm of a group applies the shared world updates ([#67](https://github.com/blairham/ForeverCore/issues/67)) ([4eebc18](https://github.com/blairham/ForeverCore/commit/4eebc1878f20043b83d8a870665f461dca1ec1fc))

## [0.1.44-rc.4](https://github.com/blairham/ForeverCore/compare/v0.1.44-rc.3...v0.1.44-rc.4) (2026-12-19)


### Fixed

* **world:** .tele CityOfDalaran lands at the dungeon start ([d7c0bb1](https://github.com/blairham/ForeverCore/commit/d7c0bb138cb6eab7d631b77c5ca62a67875cb5e9))

## [0.1.44-rc.3](https://github.com/blairham/ForeverCore/compare/v0.1.44-rc.2...v0.1.44-rc.3) (2026-12-19)


### Added

* **sync:** upstream forever-bots, client 1.60.1.71542 ([488c0bb](https://github.com/blairham/ForeverCore/commit/488c0bb58a11d5a56583e832df18b8b289885d3a))

## [0.1.44-rc.2](https://github.com/blairham/ForeverCore/compare/v0.1.44-rc.1...v0.1.44-rc.2) (2026-12-18)


### Fixed

* **bots:** the bot bridge takes --keep-alive again ([#61](https://github.com/blairham/ForeverCore/issues/61)) ([e7f9826](https://github.com/blairham/ForeverCore/commit/e7f9826e68d1edc7d7af321c84715a3f291e9f2d))

## [0.1.44-rc.1](https://github.com/blairham/ForeverCore/compare/v0.1.43-rc.6...v0.1.44-rc.1) (2026-12-18)


### Added

* **sync:** upstream forever-bots 0.1.43 ([#54](https://github.com/blairham/ForeverCore/issues/54)) ([93469ca](https://github.com/blairham/ForeverCore/commit/93469cae813041d43f5a5dcafe0ea0a9be57c6bd))

## [0.1.43-rc.6](https://github.com/blairham/ForeverCore/compare/v0.1.43-rc.5...v0.1.43-rc.6) (2026-12-16)


### Added

* realm groups, and ruleset switches land on character select or creation ([61ce93e](https://github.com/blairham/ForeverCore/commit/61ce93e4ecd5154a2e2c13cf7fefdceeff497612))


### Fixed

* **docker:** stop promptly with tini as PID 1 and a database wait that exits on TERM ([#50](https://github.com/blairham/ForeverCore/issues/50)) ([8d97da9](https://github.com/blairham/ForeverCore/commit/8d97da941d815f88a8e87006c5b15c443b797df8))

## [0.1.43-rc.5](https://github.com/blairham/ForeverCore/compare/v0.1.43-rc.4...v0.1.43-rc.5) (2026-12-16)


### Added

* adopt the central login's upstream branches ([766f3ac](https://github.com/blairham/ForeverCore/commit/766f3acb4ba1f0dcc864ea004821f9176347894b))
* **docker:** realms on a central login ([#45](https://github.com/blairham/ForeverCore/issues/45)) ([9092bf8](https://github.com/blairham/ForeverCore/commit/9092bf8312e6e4b9c47f1cabaa80cb00ed8df1ec))

## [0.1.43-rc.4](https://github.com/blairham/ForeverCore/compare/v0.1.43-rc.3...v0.1.43-rc.4) (2026-12-15)


### Added

* **commands:** .item enchant puts a permanent enchant on an equipped item ([4021dfa](https://github.com/blairham/ForeverCore/commit/4021dfaa52b9604e747ac2be8755bda3502563fc))

## [0.1.43-rc.3](https://github.com/blairham/ForeverCore/compare/v0.1.43-rc.2...v0.1.43-rc.3) (2026-12-15)


### Fixed

* **account-data:** account-wide keybindings survive a relog on 71139+ clients ([30484e2](https://github.com/blairham/ForeverCore/commit/30484e279573545548076e7ca22b01bc488906b5))
* **docker:** images name the commit they were built from ([#34](https://github.com/blairham/ForeverCore/issues/34)) ([49c926d](https://github.com/blairham/ForeverCore/commit/49c926dcc6f298c77d95ae35bb4dc0cbab99f10b))
* **skills:** Skyborne characters save again ([#35](https://github.com/blairham/ForeverCore/issues/35)) ([83b3a84](https://github.com/blairham/ForeverCore/commit/83b3a84a23277a38775a5966d06439312dafb24c))

## [0.1.43-rc.2](https://github.com/blairham/ForeverCore/compare/v0.1.43-rc.1...v0.1.43-rc.2) (2026-12-14)


### Added

* **sync:** upstream forever-bots, 0.1.42.1 and three bot fixes ([#29](https://github.com/blairham/ForeverCore/issues/29)) ([55ca7df](https://github.com/blairham/ForeverCore/commit/55ca7dfa623a02b0c6349bcbe321de3afdcd80c9))


### Fixed

* **build:** eks builds with warnings as errors on Linux, macOS and Windows ([#24](https://github.com/blairham/ForeverCore/issues/24)) ([658426e](https://github.com/blairham/ForeverCore/commit/658426e2cb774e57f7fc57e8c9eb055b85c53f31))


### CI

* **release:** a feat advances the rc number below 1.0, not the minor version ([#32](https://github.com/blairham/ForeverCore/issues/32)) ([e7f5373](https://github.com/blairham/ForeverCore/commit/e7f5373f229478c97bcd9a5d261786ba8344b098))

## [0.1.43-rc.1](https://github.com/blairham/ForeverCore/compare/v0.0.0...v0.1.43-rc.1) (2026-12-14)


### Fixed

* **release:** server releases are 0.1.43-rc.N prereleases named "Forever ..." ([#23](https://github.com/blairham/ForeverCore/issues/23)) ([9d9d427](https://github.com/blairham/ForeverCore/commit/9d9d42709f618a39c12f8f32873b300386928f55))
* **release:** the GitHub roles trust the repositories' immutable OIDC subjects ([#19](https://github.com/blairham/ForeverCore/issues/19)) ([0440467](https://github.com/blairham/ForeverCore/commit/0440467ff641bd0b2317c0e2cba0d7eff7540698))

## 0.0.0 (2026-12-13)


### Added

* **release:** release-please on eks, images built on release, deploys approved in production ([#17](https://github.com/blairham/ForeverCore/issues/17)) ([ce27589](https://github.com/blairham/ForeverCore/commit/ce275894a0fe0995921a41547b5199d94df5f575))
