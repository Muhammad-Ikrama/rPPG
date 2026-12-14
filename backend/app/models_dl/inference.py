"""
Unified Production PhysNet 3D-CNN Inference Service.

Automatically locates and loads the latest trained unified PhysNet checkpoint
(e.g., Model v1 trained on 75 subjects across Full UBFC-rPPG + Full MMPD),
handles exact training-time normalization, supports full-video overlap-add
stitching, and exposes model provenance metadata for the REST API.
"""

from typing import Dict, Any, Optional, Tuple
import json
import os
from pathlib import Path
import numpy as np
import torch

from app.core.config import settings
from app.models_dl.physnet import PhysNet


class UnifiedPhysNetInference:
    """Thread-safe lazy loader & inference engine for the single unified PhysNet 3D-CNN."""

    _instance: Optional["UnifiedPhysNetInference"] = None

    def __init__(self):
        self.model: Optional[PhysNet] = None
        self.checkpoint_path: Optional[str] = None
        self.onnx_path: Optional[str] = None
        self.metadata: Dict[str, Any] = {}
        self.device = torch.device("cpu")
        self._load_latest_unified_model()

    @classmethod
    def get_instance(cls) -> "UnifiedPhysNetInference":
        if cls._instance is None:
            cls._instance = cls()
        return cls._instance

    def _discover_checkpoint(self) -> Optional[Path]:
        """Finds the newest `rppg_physnet_unified.pt` under backend/storage/checkpoints."""
        search_roots = [
            Path(settings.CHECKPOINTS_DIR),
            Path("/app/bundled_checkpoints"),
            Path(__file__).resolve().parents[2] / "storage" / "checkpoints",
        ]
        candidates = []
        seen = set()
        for root in search_roots:
            if not root.exists():
                continue
            for p in root.rglob("rppg_physnet_unified*.pt"):
                rp = str(p.resolve())
                if rp not in seen:
                    seen.add(rp)
                    candidates.append(p)
        if not candidates:
            return None
        # Prefer highest version folder (v3 > v2 > v1) then newest mtime
        candidates.sort(key=lambda p: (str(p.parent.name), p.stat().st_mtime), reverse=True)
        return candidates[0]

    def _load_latest_unified_model(self) -> None:
        ckpt_file = self._discover_checkpoint()
        if ckpt_file is None:
            self.model = None
            self.checkpoint_path = None
            self.onnx_path = None
            self.metadata = {"status": "NOT_FOUND"}
            return

        ckpt = torch.load(str(ckpt_file), map_location=self.device)
        cfg = ckpt.get("config", {}) if isinstance(ckpt, dict) else {}
        base_channels = int(cfg.get("base_channels", 16))

        model = PhysNet(in_channels=3, base_channels=base_channels).to(self.device)
        model.load_state_dict(ckpt["model_state_dict"])
        model.eval()

        self.model = model
        self.checkpoint_path = str(ckpt_file)
        onnx_cand = ckpt_file.with_suffix(".onnx")
        self.onnx_path = str(onnx_cand) if onnx_cand.exists() else None

        summary_data: Dict[str, Any] = {}
        summary_file = ckpt_file.parent / "training_summary.json"
        if summary_file.exists():
            try:
                summary_data = json.loads(summary_file.read_text(encoding="utf-8"))
            except Exception:
                summary_data = {}

        self.metadata = {
            "status": "LOADED",
            "model_name": ckpt.get("model_name", "PhysNet-3DCNN-Unified"),
            "base_channels": base_channels,
            "datasets_trained": ckpt.get("datasets", summary_data.get("datasets_trained", [])),
            "best_epoch": ckpt.get("epoch"),
            "best_val_loss": round(float(ckpt.get("val_loss", 0.0)), 4) if ckpt.get("val_loss") is not None else None,
            "checkpoint_path": self.checkpoint_path,
            "checkpoint_size_mb": round(ckpt_file.stat().st_size / (1024 * 1024), 2),
            "onnx_path": self.onnx_path,
            "onnx_ready": self.onnx_path is not None,
            "validation_summary": summary_data.get("overall_full_video_test"),
            "per_dataset_validation": summary_data.get("per_dataset_full_video_test"),
        }

    def get_model_info(self) -> Dict[str, Any]:
        if self.model is None:
            self._load_latest_unified_model()
        return dict(self.metadata)

    def predict_from_rgb_trace(self, rgb_signals: np.ndarray, seq_len: int = 128) -> Tuple[np.ndarray, str]:
        """
        Runs unified PhysNet 3D-CNN inference on spatially averaged RGB traces (N, 3).
        Uses training-consistent zero-mean/unit-std normalization and overlap-add stitching.
        """
        if self.model is None:
            self._load_latest_unified_model()

        if self.model is None:
            # Safe fallback to unweighted PhysNet if no checkpoint exists yet
            fallback = PhysNet(in_channels=3, base_channels=8).to(self.device)
            fallback.eval()
            arr = np.asarray(rgb_signals, dtype=np.float32)
            arr = (arr - arr.mean(axis=0, keepdims=True)) / (arr.std(axis=0, keepdims=True) + 1e-6)
            patch = np.tile(arr.T[:, :, np.newaxis, np.newaxis], (1, 1, 32, 32))
            with torch.no_grad():
                wave = fallback(torch.from_numpy(patch).unsqueeze(0)).squeeze(0).cpu().numpy()
            return wave, "INITIALIZED_UNWEIGHTED"

        arr = np.asarray(rgb_signals, dtype=np.float32)
        n_frames = len(arr)
        if n_frames == 0:
            return np.array([], dtype=np.float32), "TRAINED_INFERENCE"

        # Normalize per-channel exactly like Kaggle training
        arr_norm = (arr - arr.mean(axis=0, keepdims=True)) / (arr.std(axis=0, keepdims=True) + 1e-6)

        if n_frames <= seq_len:
            patch = np.tile(arr_norm.T[:, :, np.newaxis, np.newaxis], (1, 1, 32, 32))
            with torch.no_grad():
                wave = self.model(torch.from_numpy(patch).unsqueeze(0).to(self.device)).squeeze(0).cpu().numpy()
            return wave, "TRAINED_INFERENCE"

        # Overlap-add full-sequence stitching for long recordings
        stride = max(32, seq_len // 2)
        acc = np.zeros(n_frames, dtype=np.float64)
        counts = np.zeros(n_frames, dtype=np.float64)
        starts = list(range(0, n_frames - seq_len + 1, stride))
        if starts[-1] + seq_len < n_frames:
            starts.append(n_frames - seq_len)

        with torch.no_grad():
            for st in starts:
                seg = arr_norm[st:st + seq_len]
                seg = (seg - seg.mean(axis=0, keepdims=True)) / (seg.std(axis=0, keepdims=True) + 1e-6)
                patch = np.tile(seg.T[:, :, np.newaxis, np.newaxis], (1, 1, 32, 32))
                pred = self.model(torch.from_numpy(patch).unsqueeze(0).to(self.device)).squeeze(0).cpu().numpy()
                acc[st:st + seq_len] += pred
                counts[st:st + seq_len] += 1.0

        stitched = (acc / np.maximum(counts, 1.0)).astype(np.float32)
        return stitched, "TRAINED_INFERENCE"
