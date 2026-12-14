# Model Version 1 (v1) — Unified rPPG PhysNet 3D-CNN Training & Validation Report

**Project:** Development and Validation of an rPPG-Based System for Non-Contact Vital Sign Monitoring  
**Model Version:** **Version 1 (Unified Multi-Dataset Baseline)**  
**Model File:** `backend/storage/checkpoints/v1_ubfc_mmpd/rppg_physnet_unified.pt` (**2.64 MB**)  
**Kaggle Cloud Run:** https://www.kaggle.com/code/ikarmam/rppg-physnet-unified-ubfc-mmpd  
**Training Environment:** 100% Kaggle Cloud (**2× NVIDIA Tesla T4 GPUs**, 15.6 GB VRAM each) — **0 MB downloaded & 0% load on local PC**

---

## 1. Executive Summary

In **Version 1**, we trained **ONE single unified 3D-CNN model (`PhysNet`)** simultaneously on **two complete public video datasets** (**UBFC-rPPG** desktop webcams + **MMPD** smartphone cameras — **75 unique people, 47.13 GB of raw video**).

Using a strict **70% / 15% / 15% person-level zero-leakage split**:
- **52 people (70%)** — Training (1,459 clips)
- **11 people (15%)** — Validation (160 clips)
- **12 completely unseen people (15%)** — Full-video Test Evaluation (7 UBFC-rPPG + 5 MMPD)

**Headline Results (12 Unseen Full Videos):**
- **Overall Heart Rate MAE:** **1.89 BPM**
- **Overall RMSE:** **3.69 BPM**
- **Overall Pearson Correlation ($r$):** **0.985 (98.5%)**
- **Bland-Altman Bias:** **+1.74 BPM** (95% LoA: **$-4.62$ to $+8.11\text{ BPM}$**)

---

## 2. Datasets Used in Version 1

| Dataset | Camera Type | People / Videos | Size per Video | Total Cloud Size | Reference Sensor |
| :--- | :--- | :---: | :---: | :---: | :--- |
| **UBFC-rPPG** (`malekdinarito/ubfc-rppg-dataset`) | Desktop Webcam ($640 \times 480$, 30 fps, `.avi`) | **42 people / 42 videos** | **1.36 – 1.80 GB** (avg ~1.75 GB) | **31.97 GB** *(~70 GB raw)* | Contec CMS50E pulse oximeter |
| **MMPD** (`aditianilp/mmpd-dataset-1/2/3`) | Samsung Galaxy S22 Ultra (`.mat`) | **33 people / 33 files** | **400 – 502 MB** (avg ~0.46 GB) | **15.16 GB** | HKH-11C finger pulse sensor |
| **Combined Total** | **Webcam + Smartphone** | **75 unique people** | — | **47.13 GB** *(0 MB on PC)* | Finger PPG / BVP |

---

## 3. Full-Video Held-Out Test Results (12 Unseen Subjects)

| Scope | Unseen Full Videos | MAE (BPM) | RMSE (BPM) | Pearson $r$ | Bias (BPM) | 95% LoA (BPM) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **OVERALL (Unified Model)** | **12** | **1.89** | **3.69** | **0.985** | **+1.74** | **$-4.62$ to $+8.11$** |
| **UBFC-rPPG (Desktop Webcam)** | 7 | **1.61** | **3.80** | **0.981** | +1.48 | $-5.38$ to $+8.35$ |
| **MMPD (Smartphone Camera)** | 5 | **2.29** | **3.52** | **0.971** | +2.11 | $-3.40$ to $+7.62$ |

---

## 4. Saved Project Files
- `backend/storage/checkpoints/v1_ubfc_mmpd/rppg_physnet_unified.pt` (`2.64 MB`)
- `backend/storage/checkpoints/v1_ubfc_mmpd/training_summary.json`
- `backend/storage/checkpoints/v1_ubfc_mmpd/thesis_evaluation_plots.png` (`0.21 MB`)
- `notebooks/kaggle_training_pipeline.ipynb`
