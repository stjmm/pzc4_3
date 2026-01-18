# Zadanie 4_3

## Wymagane programy
- AWS CLI v2
- jq

## Pliki w repozytorium
- deploy.sh (tworzy infrastrukture)
- z4_1_webservice (plik binarny aplikacji)
- README.md (ta dokumentacja)

## Konfiguracja dostepu (AWS Credentials)
1. Uruchom Learner Lab w AWS Academy.
2. Kliknij przycisk "AWS Details".
3. Kliknij "AWS CLI: show".
4. Skopiuj tekst zaczynajacy sie od "export AWS..." i wklej go do swojego terminala lub do pliku "~/.aws/credentials"

## Instrukcja uruchomienia
1. Nadaj uprawnienia do plikow:
   chmod +x deploy.sh cleanup.sh z4_1_webservice

2. Uruchom skrypt:
   ./deploy.sh

3. Po zakonczeniu skrypt wyswietli URL do aplikacji.
