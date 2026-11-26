import os
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen


TARGET_HOST = os.environ.get("TARGET_HOST", "127.0.0.1")
TARGET_PORT = int(os.environ.get("TARGET_PORT", "80"))
REQUEST_COUNT = 3000
TIMEOUT_SECONDS = 10


def main() -> None:
    url = f"http://{TARGET_HOST}:{TARGET_PORT}/"
    successful = 0
    failed = 0
    status_codes: dict[int, int] = {}

    print(f"Enviando {REQUEST_COUNT} requisições para {url}")

    for request_number in range(1, REQUEST_COUNT + 1):
        request = Request(url, headers={"User-Agent": "stress-test/1.0"})

        try:
            with urlopen(request, timeout=TIMEOUT_SECONDS) as response:
                status_code = response.status
                status_codes[status_code] = status_codes.get(status_code, 0) + 1
                successful += 1
        except HTTPError as error:
            status_codes[error.code] = status_codes.get(error.code, 0) + 1
            failed += 1
        except (URLError, TimeoutError, OSError):
            failed += 1

        if request_number % 100 == 0:
            print(f"Progresso: {request_number}/{REQUEST_COUNT}")

    print("Resultado:")
    print(f"  Sucessos: {successful}")
    print(f"  Falhas: {failed}")

    if status_codes:
        codes = ", ".join(
            f"{status_code}: {count}"
            for status_code, count in sorted(status_codes.items())
        )
        print(f"  Códigos HTTP: {codes}")


if __name__ == "__main__":
    main()
