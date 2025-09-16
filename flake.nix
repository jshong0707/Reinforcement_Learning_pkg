{
  description = "MuJoCo + SB3 (Walker2D) env — Nix provides heavy deps, sb3 via PyPI; CPU & CUDA shells";

  #! inputs: 이 플레이크가 의존하는 다른 플레이크(소스)를 선언
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.05"; #! nixpkgs.url: 패키지 저장소의 버전 선택
    flake-utils.url = "github:numtide/flake-utils"; #! flake-utils.url: 여러 시스템 지원을 위한 유틸리티 ex: x86_64-linux, aarch64-linux 등
  };
  
  #! outputs: 이 플레이크가 제공하는 결과물(패키지, dev shell, 앱 등)을 정의
  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = import nixpkgs {
          inherit system;
          config.allowUnfree = true;
        };
        lib = pkgs.lib;

        # Python 3.12 사용 (패키지 커버리지/호환성 양호)
        py = pkgs.python312;
        ps = pkgs.python312Packages;

        # 토치: 채널에 따라 이름이 pytorch 또는 torch 인 경우가 있어 분기
        pytorchCpu  = if ps ? pytorch then ps.pytorch else ps.torch;
        pytorchCuda = (if ps ? pytorch then ps.pytorch else ps.torch).override {
          cudaSupport  = true;
          cudnnSupport = true;
        };

        #! cpu사용 파이썬 런타임 번들
        basePyCpu = py.withPackages (p: [ #! p: p를 입력으로 받고 리스트를 반환하는 람다함수
          p.numpy
          p.scipy
          p.matplotlib
          p.gymnasium
          p.mujoco
          p.glfw
          p.pyopengl
          p.packaging
          pytorchCpu
          p.pip
          p.setuptools
          p.wheel
          p.virtualenv
        ]);

        #! Cuda사용 파이썬 런타임 번들
        basePyCuda = py.withPackages (p: [
          p.numpy
          p.scipy
          p.matplotlib
          p.gymnasium
          p.mujoco
          p.glfw
          p.pyopengl
          p.packaging
          pytorchCuda
          p.pip
          p.setuptools
          p.wheel
          p.virtualenv
        ]);

        # OpenGL/GLFW/X11 런타임 + 점검 도구
        runtimeLibs = with pkgs; [
          glfw
          mesa
          libGL
          libGLU
          xorg.libX11
          xorg.libXcursor
          xorg.libXrandr
          xorg.libXinerama
          xorg.libXext
          xorg.xorgserver
          mesa-demos   # glxinfo, glxgears
          pciutils     # lspci
          git
        ];

        #! shellHook: nix develop으로 dev shell 진입 시 실행되는 스크립트

        # venv 안에 sb3 설치(없을 때만) + 활성화
        # --system-site-packages 로 venv 가 Nix 제공 패키지(토치/짐/뮤조코)를 볼 수 있게 함.
        mkVenvHook = pyInterp: ''
          export MUJOCO_GL=glfw
          if [ ! -d .venv ]; then
            ${pyInterp}/bin/python -m venv --system-site-packages .venv
          fi
          source .venv/bin/activate
          python - <<'PY'
import importlib.util, sys
sys.exit(0 if importlib.util.find_spec("stable_baselines3") else 1)
PY
          if [ $? -ne 0 ]; then
            echo "[devShell] Installing stable-baselines3 from PyPI (pinned)…"
            # SB3 는 PyTorch>=2.3, Gymnasium>=0.29 요구. 토치/짐은 Nix가 제공하므로 --no-deps 로 충돌 방지.
            pip install --no-deps stable-baselines3==2.6.0
          fi
        '';

        # 앱 래퍼: venv 활성화 뒤 스크립트 실행
        mkApp = name: pyInterp: scriptPath:
          pkgs.writeShellApplication {
            inherit name;
            runtimeInputs = runtimeLibs ++ [ pyInterp ];
            text = ''
              export MUJOCO_GL=glfw
              if [ ! -d .venv ]; then
                ${pyInterp}/bin/python -m venv --system-site-packages .venv
              fi
              . ./.venv/bin/activate
              python - <<'PY'
import importlib.util, sys
sys.exit(0 if importlib.util.find_spec("stable_baselines3") else 1)
PY
              if [ $? -ne 0 ]; then
                echo "[app] Installing stable-baselines3 from PyPI (pinned)…"
                pip install --no-deps stable-baselines3==2.6.0
              fi
              exec python ${scriptPath} "$@"
            '';
          };
      in
      {
        # CPU dev shell
        devShells.default = pkgs.mkShell {
          packages = runtimeLibs ++ [ basePyCpu ];
          shellHook = mkVenvHook basePyCpu;
        };

        # CUDA dev shell
        devShells.cuda = pkgs.mkShell {
          packages = runtimeLibs ++ [
            basePyCuda
            pkgs.cudaPackages.cudatoolkit
            pkgs.cudaPackages.cudnn
          ];
          shellHook = ''
            ${mkVenvHook basePyCuda}
            # CUDA 런타임 경로
            export LD_LIBRARY_PATH=${pkgs.cudaPackages.cudatoolkit}/lib:${pkgs.cudaPackages.cudnn}/lib:$LD_LIBRARY_PATH
            echo "[cuda shell] Quick CUDA check:"
            python - <<'PY'
import torch
print("CUDA available:", torch.cuda.is_available())
print("Device count  :", torch.cuda.device_count())
print("CUDA version  :", getattr(torch.version, "cuda", None))
print("Device 0      :", torch.cuda.get_device_name(0) if torch.cuda.is_available() else "-")
PY
          '';
        };

        # 원클릭 실행 (현재 디렉토리 기준으로 .venv 활성화 후 실행)
        apps = {
          train    = { type = "app"; program = "${mkApp "train"    basePyCpu "./Train.py"}/bin/train"; };
          test     = { type = "app"; program = "${mkApp "test"     basePyCpu "./Test.py"}/bin/test"; };
          continue = { type = "app"; program = "${mkApp "continue" basePyCpu "./continue_train.py"}/bin/continue"; };
        };
      });
}
