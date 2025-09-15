{
  description = "Jinsong Hong Reinforcement Learning Package";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-24.05";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = import nixpkgs {
          inherit system;
          # 일부 바이너리 패키지(torch-bin 등)를 사용할 수도 있어서 허용합니다.
          config.allowUnfree = true;
        };

        # PyPI 생태계 호환성이 넓은 3.11로 고정
        python = pkgs.python311;

        # 파이썬 런타임(해당 프로젝트에 필요한 패키지 번들)
        pythonEnv = python.withPackages (ps: with ps; [
          numpy
          scipy
          matplotlib
          gymnasium
          mujoco           # pip의 `mujoco` 파이썬 바인딩
          glfw             # pip의 `glfw`
          pyopengl         # pip의 `PyOpenGL`
          stable-baselines3
          torch            # CPU 기본; CUDA는 별도 주석 참고
          # tensorboard    # 필요 시 주석 해제
        ]);

        # GLFW 렌더링 및 X11 창 생성을 위한 시스템 라이브러리들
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
          # 원격/헤드리스 환경에서 Xvfb 등을 쓸 때 유용
          xorg.xorgserver
        ];

        # 현재 작업 디렉토리(프로젝트 루트)에서 파이썬 스크립트를 실행하는 래퍼
        mkApp = name: scriptPath:
          pkgs.writeShellApplication {
            inherit name;
            runtimeInputs = runtimeLibs ++ [ pythonEnv ];
            text = ''
              # 환경 코드에서 이미 MUJOCO_GL="glfw" 로 강제하지만,
              # 쉘에서도 동일하게 명시(가독성/명시성 목적).
              export MUJOCO_GL=glfw
              exec ${pythonEnv}/bin/python ${scriptPath} "$@"
            '';
          };
      in
      {
        # 개발용 쉘: `nix develop` 로 진입
        devShells.default = pkgs.mkShell {
          packages = runtimeLibs ++ [ pythonEnv ];
          shellHook = ''
            export MUJOCO_GL=glfw
            echo
            echo "MuJoCo + SB3 dev shell is ready."
            echo "Examples:"
            echo "  python Train.py"
            echo "  python Test.py ppo_walker2d_model.zip"
            echo "  python continue_train.py -path models/PPO_9900000_steps.zip --continue-training"
            echo
          '';
        };

        # 원클릭 실행용 앱들: `nix run .#train` 등
        apps = {
          train    = { type = "app"; program = "${mkApp "train"    "./Train.py"}/bin/train"; };
          test     = { type = "app"; program = "${mkApp "test"     "./Test.py"}/bin/test"; };
          continue = { type = "app"; program = "${mkApp "continue" "./continue_train.py"}/bin/continue"; };
        };
      });
}
