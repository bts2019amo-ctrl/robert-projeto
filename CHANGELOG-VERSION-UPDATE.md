# Version Update — 3105 free-path merge

## O que mudou

### 1. SupportPolicy.swift
- Ranges alinhados com 3105 free path + cobertura estendida deste projeto
- iOS 16.0–16.7.x
- iOS 17.0–17.7.x
- iOS 18.0–18.7.10 (antes 18.7.9 / 3105 tinha 18.7.1)
- iOS 26.0–26.7.2
- iOS 27.0–27.2.1 + 27.3 beta1 (24C5037i)
- Builds 27.0: 24A5355q (3105) + 24A5355c + 24A5370h + 24A5380h + 24A5390f
- `isSupported` agora consulta `ExtendedVersionUnlock.isUnlocked`
- Novo `allowsFreeAccess` — free path sem key paga

### 2. ExtendedVersionUnlock.swift
- Reescrito e ligado de verdade no SupportPolicy (antes existia mas não era chamado)
- Mesma cobertura de ranges

### 3. App.swift
- Gate de licença: se a versão está em free path (`allowsFreeAccess`), **não exige key paga**
- Calculadora → (free path OU license) → game select → ContentView
- Key paga continua disponível para AirLift / recursos extras

## Como funciona agora

| Versão | Path | Key paga? |
|--------|------|-----------|
| 16–18.7.10, 26.x, 27 betas listados | Kernel nativo (free) | Não |
| Fora desses ranges | AirLift / unsupported | Sim (ou AirLift) |

Offsets.m não mudou (já era idêntico ao 3105).
