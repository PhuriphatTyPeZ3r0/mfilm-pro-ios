# M·Film Pro — iPhone SE (2020) Edition

Native SwiftUI + AVFoundation + Metal 3 + Shared C++17 Linear RAW film camera calibrated for **iPhone SE (2nd gen, 2020)** (`A13 Bionic · 4.7" 750×1334px @2x · 3 GB RAM · 12MP f/1.8 OIS`).

## Features
- **68 Authentic M-Film v0.2.4 33³ Cineon 3D LUTs** (exact tetrahedral interpolation + SHA-256 verified)
- **Metal 3 Multi-Pass Emulsion Pipeline**: Pre-emulsion Optical Disc/Swirl Bokeh (`VNGeneratePersonSegmentationRequest` on A13 Neural Engine) → Non-self-blowing Halation → Cineon 3D LUT → Physically-Weighted Clumped Silver Grain → Focus Peaking → Retro Quartz Date Stamp
- **True 14-bit Linear RAW + 4× Multi-Frame Bayer Stacking**: Shared C++17 coarse-to-fine alignment + Tukey ghost rejection + Malvar-He-Cutler 5×5 demosaic → `RGBA16Float` Metal HDR → Cineon 3D LUT + embedded 256px RGB DNG thumbnail
- **Pro Manual Controls**: Manual ISO, Shutter Speed, EV Bias, Manual Focus + Focus Peaking, Kelvin + Tint WB, OIS, Live 64-bin Histogram, `1x / 1.5x / 2x` crop framing guide
- **Hybrid Instant + 35mm Roll Darkroom**: Shoot 36-exp latent 14-bit RAW rolls, batch develop, or import any iPhone JPEG/HEIC/DNG (automatic `CIRAWFilter` fallback for external Lossless-JPEG DNGs)

## Build Unsigned `.ipa` from Windows (100% Free via GitHub Actions)
1. Push this repo to GitHub (**Public** = unlimited free `macos-15` minutes; **Private** = 200 free macOS minutes/month).
2. Open **Actions → Build M-Film Pro iOS Unsigned IPA (iPhone SE 2020) → Run workflow** (or run `gh workflow run build-ios-ipa.yml`).
3. Download the **`MFilmPro-iPhoneSE2020-Unsigned-IPA`** artifact (`MFilmPro-iPhoneSE2020-Unsigned.ipa`).

## Free Sideload onto iPhone SE (2020) from Windows
1. Install **Sideloadly** (free, Windows) and connect iPhone SE (2020) via Lightning-USB.
2. Drag `MFilmPro-iPhoneSE2020-Unsigned.ipa` into Sideloadly, enter your personal Apple ID (free, no $99/yr Developer account needed), click **Start**.
3. On iPhone SE (2020):
   - **Settings → Privacy & Security → Developer Mode → ON** (iOS 16+)
   - **Settings → General → VPN & Device Management → Trust your Apple ID**
4. Launch **M·Film Pro**! (Enable Sideloadly Wi-Fi auto-refresh so the free 7-day certificate renews automatically.)
