# discourse-robot-mcp

Dodatak za Discourse koji ugrađenom Discourse MCP serveru dodaje alate za IT tim:
Claude (claude.ai, desktop, Claude Code) piše dokumentaciju o urađenom poslu i objavljuje je u IT-Wiki
pod imenom prijavljenog korisnika, bez lozinki.
Na mjestu lozinke Claude ostavlja prazno mjesto za trezor (`[vault ask="naziv"]`, plugin
[discourse-secret-vault](https://github.com/adopilot/discourse-secret-vault)), a korisnik je poslije sam upiše.

## Alati

| Alat | Šta radi |
|---|---|
| `robot_search` | Pretraga svih tema koje korisnik vidi (ili samo `robot_mcp_read_categories` ako je podešeno) |
| `robot_read_topic` | Čitanje teme; uz svaki post `images` i `attachments` (metapodaci priloga) |
| `robot_read_image` | Slika (png, jpg, gif, webp) iz posta koji korisnik vidi, za screenshotove grešaka |
| `robot_check_secrets` | Provjera nacrta na lozinke, ključeve i tokene |
| `robot_wiki_create_topic` | Nova tema u IT-Wiki (odbija tekst sa tajnama) |
| `robot_wiki_reply` | Dopuna postojeće teme u IT-Wiki (odbija tekst sa tajnama) |
| prompt `robot.dokumentuj` | Obrazac i pravila za dokumentaciju |
| `robot_my_tasks` | Moje otvorene, neriješene dodjele (kao `/latest?assigned=<korisnik>&solved=no&status=open`), zadnje javljane na vrhu |
| `robot_task_context` | Prvi post i zadnji odgovori dodijeljene teme, sa `images` i `attachments` |
| `robot_team_tasks` | Samo čitanje: otvorene teme dodijeljene IT timu i nedodijeljene u `robot_mcp_team_task_categories` |
| `robot_task_reply` | Odgovor u temu koja je trenutno dodijeljena korisniku (status, urađeno, sljedeći koraci, pitanje) |
| prompt `robot.javi` | Tok i obrazac za „javi ovo na forum“ |
| `robot_task_solve` | Označi post kao rješenje u mojoj temi (samo kad korisnik izričito kaže) |
| `robot_task_close` | Zatvori moju temu, po želji uz napomenu (traži `confirmed=true`) |
| `robot_task_reassign` | Prebaci moju temu kolegi iz IT tima, po želji uz napomenu (traži `confirmed=true`) |
| prompt `robot.ocisti` | Pregled starih obaveza i prijedlog šta riješiti, zatvoriti ili prebaciti |

`robot_my_tasks` za čišćenje prima `sort: "oldest"` i `inactive_days`, a za svaku temu vraća `last_poster`
i `waiting_on_it` (zadnji je pisao neko izvan IT tima). `robot_task_reply` i `robot_task_solve` vraćaju
`erp_time_url`: link na ERP formu za upis utrošenog vremena za taj post (postavka `robot_mcp_erp_task_url`,
ista forma kao dugme ✓ u meniju posta).

Wiki alati pišu samo u kategoriju iz `robot_mcp_wiki_category_id`, a čitaju samo iz nje i iz
`robot_mcp_read_categories` (tačne kategorije, bez potkategorija).

Alati za zadatke ne gledaju kategoriju nego dodjelu (discourse-assign): čitaju i pišu samo u teme koje su
**u tom trenutku** dodijeljene prijavljenom korisniku. Dodjela se provjerava pri svakoj objavi, pa reassign
odmah važi. Za zatvorenu ili riješenu temu traži se dodatna potvrda (`confirm_closed`).
Zatvaranje i prebacivanje se odbijaju bez `confirmed=true`, a prebaciti se može samo članu grupa iz
`robot_mcp_allowed_groups`. Prava foruma i dalje važe (guardian): ko ne može zatvoriti temu na forumu,
ne može ni kroz Claude.

## Slike iz postova (`robot_read_image`)

`robot_read_topic` i `robot_task_context` uz svaki post vraćaju `images`, npr.:

```json
{ "post_id": 123, "post_number": 1, "images": [{ "upload": "upload://a1B2c3.png", "filename": "greska.png", "width": 1920, "height": 1080 }], "attachments": [] }
```

Claude zatim pozove `robot_read_image` sa `{"upload": "upload://a1B2c3.png", "post_id": 123}` i dobije sliku
(MCP `content` tipa `image`) i kratke metapodatke (ime, dimenzije, veličina, `post_url`).

Provjere:
- samo članovi grupa iz `robot_mcp_allowed_groups`; najviše 30 slika u minuti po korisniku;
- slika mora biti u postu koji korisnik vidi (Guardian), post i tema nisu obrisani, a ako je podešeno
  `robot_mcp_read_categories`, post je u jednoj od tih kategorija; sa `post_id` mora biti baš taj post;
- slike iz privatnih poruka samo uz scope `mcp:private-messages:read`; secure uploads prate pravila foruma;
- samo png, jpg/jpeg, gif i webp; ostali prilozi (pdf, xlsx) se samo navode u `attachments`;
- slika veća od 1568 px ili 3,5 MB se umanjuje (OptimizedImage, keširano). Original preko 20 MB se odbija
  bez preuzimanja, a odgovor mora stati u `mcp_max_response_bytes` (zadano 5 MB, base64 je za trećinu veći).

## Timski pregled (`robot_team_tasks`)

Otvorene, neriješene teme dodijeljene bilo kome iz IT tima (ili grupi IT tima), plus nedodijeljene otvorene
teme u kategorijama iz `robot_mcp_team_task_categories` (prazno = samo dodijeljene). Filteri: `username`,
`keywords`, `waiting_on_it`, `inactive_days`, `include_unassigned`, `sort` (`recent`/`oldest`). Format je kao
`robot_my_tasks`, uz `assigned_to`. Ništa ne mijenja i vidi samo teme koje prijavljeni korisnik smije vidjeti.

Alate mogu koristiti samo članovi grupa iz `robot_mcp_allowed_groups`.

## Ko pita: `X-Robot-User` za vanjske MCP servere (v0.7)

Discourse AI botu se može dodati vanjski MCP server (Admin → AI → MCP), ali Discourse tom serveru šalje
samo jedno fiksno zaglavlje za prijavu, isto za sve korisnike. Za servere čiji ID stoji u
`robot_mcp_user_header_servers` plugin uz svaki poziv alata dodaje zaglavlje `X-Robot-User` sa forumskim
korisničkim imenom osobe kojoj bot odgovara, pa servis zna ko pita (npr. za audit log).

- Zaglavlje ide samo navedenim serverima, nikad drugima.
- Health check i sinhronizacija alata idu bez zaglavlja (tada nema korisnika).
- Ako se korisnik ne zna ili ime nije `[A-Za-z0-9_.-]{1,60}`, poziv alata se ne šalje (fail-closed).

## Postavljanje

1. Instaliraj plugin (u `app.yml`: `git clone https://github.com/adopilot/discourse-robot-mcp.git`).
2. Uključi `mcp_server_enabled` i `robot_mcp_enabled`, podesi kategorije i grupe.
3. U Admin → MCP uključi `robot_*` alate i promptove (nakon nadogradnje i nove: `robot_task_solve`,
   `robot_task_close`, `robot_task_reassign`, `robot.ocisti`, a od v0.6 `robot_read_image` i `robot_team_tasks`), a grupi IT tima daj dozvole `mcp:content:read` i `mcp:content:write`.
4. U Claudeu dodaj konektor `https://<forum>/mcp`. Svaki korisnik se jednom prijavi svojim forumskim nalogom.
