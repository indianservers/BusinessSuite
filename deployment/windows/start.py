"""Initialize and run a private BusinessSuite installation."""
import getpass
import os
from pathlib import Path
import secrets
import subprocess
import sys
import webbrowser
from email_validator import EmailNotValidError, validate_email

ROOT = Path(__file__).resolve().parent.parent
STATE = Path(os.environ.get("BUSINESSSUITE_STATE", Path(os.environ["LOCALAPPDATA"]) / "BusinessSuite" / "data"))
PG = ROOT / "postgres" / "bin"
BACKEND = ROOT / "backend"
PORT = "55436"
URL = "http://127.0.0.1:1534"


def main():
    STATE.mkdir(parents=True, exist_ok=True)
    env_file = STATE / "runtime.env"
    if not env_file.exists():
        env_file.write_text(
            f"PGPASSWORD={secrets.token_hex(32)}\nSECRET_KEY={secrets.token_hex(48)}\n",
            encoding="ascii",
        )
    env = dict(os.environ, **dict(line.split("=", 1) for line in env_file.read_text().splitlines()))
    cluster = STATE / "postgres"
    if not (cluster / "PG_VERSION").exists():
        password_file = STATE / "init-password"
        password_file.write_text(env["PGPASSWORD"], encoding="ascii")
        try:
            subprocess.run([PG / "initdb.exe", "-D", cluster, "-U", "suite", "-A", "scram-sha-256",
                            "--encoding=UTF8", "--locale=C", f"--pwfile={password_file}"], check=True)
        finally:
            password_file.unlink(missing_ok=True)
    subprocess.run([PG / "pg_ctl.exe", "start", "-w", "-D", cluster, "-l", STATE / "postgres.log",
                    "-o", f"-h 127.0.0.1 -p {PORT} -c max_locks_per_transaction=256"], check=True)
    try:
        env.update(
            DATABASE_URL=f"postgresql+psycopg://suite:{env['PGPASSWORD']}@127.0.0.1:{PORT}/business_suite",
            FRONTEND_PUBLIC_URL=URL, BACKEND_CORS_ORIGINS=URL, SEED_DEMO_DATA="false",
            UPLOAD_DIR=str(STATE / "uploads"),
            REALTIME_TRANSPORT="database", PYTHONPATH=str(BACKEND),
        )
        first_run = STATE / "initialized"
        if not first_run.exists():
            email = (env.get("BOOTSTRAP_ADMIN_EMAIL") or input("BusinessSuite administrator email: ")).strip()
            password = env.get("BOOTSTRAP_ADMIN_PASSWORD") or getpass.getpass(
                "BusinessSuite administrator password (at least 12 characters): "
            )
            try:
                email = validate_email(email, check_deliverability=False).normalized
            except EmailNotValidError as error:
                raise ValueError("Enter a valid administrator email address.") from error
            if not 12 <= len(password.encode("utf-8")) <= 72:
                raise ValueError("Enter a password of 12 to 72 UTF-8 bytes.")
            env.update(BOOTSTRAP_ADMIN_EMAIL=email, BOOTSTRAP_ADMIN_PASSWORD=password)
            subprocess.run([sys.executable, "create_db.py"], cwd=BACKEND, env=env, check=True)
        import time
        from urllib.request import urlopen

        server = subprocess.Popen(
            [sys.executable, "-m", "uvicorn", "serve:application", "--host", "127.0.0.1", "--port", "1534"],
            cwd=Path(__file__).resolve().parent, env=env,
        )
        try:
            for _ in range(240):
                if server.poll() is not None:
                    raise RuntimeError("BusinessSuite failed to start.")
                try:
                    with urlopen(URL + "/health", timeout=1):
                        break
                except OSError:
                    time.sleep(1)
            else:
                raise RuntimeError("BusinessSuite did not become ready.")
            first_run.touch()
            if not os.environ.get("BUSINESSSUITE_NO_BROWSER"):
                webbrowser.open(URL)
            server.wait()
        finally:
            if server.poll() is None:
                server.terminate()
                server.wait()
    finally:
        subprocess.run([PG / "pg_ctl.exe", "stop", "-w", "-D", cluster, "-m", "fast"], check=True)


if __name__ == "__main__":
    main()
