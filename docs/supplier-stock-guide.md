# Supplier stock: a distributor's stock list on the glasses

*Avenkin · a guide for partners · December 2026*

A technician asks "Does Northside have QMX90-12?" or "Who has a 45/5 capacitor?" and hears what the distributor's branches have, read from the distributor's own Google Sheet at the moment they ask. The nearest branch that has it comes first. You set a distributor up once in the portal and offer it to any of your companies.

## First: what to ask the distributor

1. **A spreadsheet made for this.** It should hold only part number, description, branch and quantity, filled from their master sheet by a formula (`IMPORTRANGE` does this). Google shares a whole spreadsheet, every tab in it, so prices and anything private must stay in the master sheet. Prices are never read anyway.
2. **Their branches**, with addresses. The branch names must match the sheet's branch column.
3. **How they'll share it**: by link, or with an address you give them. The next section helps choose.

## Choose how phones read it

| | **By link** | **By service account** |
|---|---|---|
| The distributor | Sets the spreadsheet to "Anyone with the link", Viewer | Shares it, as Viewer, with an address you give them |
| You need | Nothing beyond the portal | A Google Cloud project (free; steps below) |
| Who can read the list | Anyone who has the link | Only phones of the companies you offer it to |
| Taking a company off | Its phones drop the link at their next profile update, but a copied link keeps working | Its phones stop at once |
| Best for | One company, or a pilot | A distributor offered to several companies |

The link and any key are never shown to your companies or their technicians.

## By link

The distributor, in Google Sheets: **Share** → under **General access**, change **Restricted** to **Anyone with the link** → role **Viewer** → **Copy link**. They send you the link.

Then add the supplier (below) with **Phones read it by** set to **Its link**.

## By service account in your own Google Cloud

You do this once per distributor. It costs nothing: the Sheets API is free and needs no billing.

1. Go to console.cloud.google.com, signed in with your Google account. Create a project, for example "Avenkin suppliers". One project holds all your distributors.
2. **APIs & Services** → **Library** → **Google Sheets API** → **Enable**.
3. **IAM & Admin** → **Service accounts** → **Create service account**. Name it after the distributor, for example "northside-stock". Skip the step that grants roles: access comes from the distributor's sharing, not from Google Cloud.
4. Open the account → **Keys** → **Add key** → **Create new key** → **JSON**. A file downloads.
5. In the portal, open the supplier (add it first, below, with **Phones read it by** set to **A service account**). Under **Service account keys**, paste the file's contents and press **Upload**. Then delete the downloaded file.
6. The page shows the account's address (it ends in `iam.gserviceaccount.com`). Send it to the distributor. They press **Share**, add that address as **Viewer**, and untick **Notify people** (the address can't receive email).

**If step 4 fails with "key creation is disabled":** your Google account belongs to a Google Workspace organisation, and new organisations block service account keys by default. As the Workspace administrator, go to **IAM & Admin** → **Organization Policies**, find **Disable service account key creation**, and set it to not enforced for this project. You may first need to give yourself the **Organization Policy Administrator** role. A plain Gmail account doesn't have this block.

**Replacing a key:** make a new key (step 4), press **Replace** on the supplier's page, then delete the old key in Google Cloud. Every company you offered the supplier to switches at once; nothing changes on any phone.

**One file per region:** if a distributor wants each contractor to see only its own region, they keep one spreadsheet per region. For a firm limit with service accounts, make one account per regional file and give each file its own **Connection** name on the supplier's page.

## Add the supplier in the portal

**Suppliers** (top menu) → **Add a supplier**:

- **Name**: the distributor's name, as technicians will say it.
- **What it supplies** (optional): one short line, such as "Lennox units and parts" or "Furnaces and furnace parts". It helps the assistant ask the right distributor.
- **Phones read it by**: **Its link** or **A service account**.
- **Offered to**: **Any of my companies** for a distributor you offer around; one company's name for a connection that reads only that company's own sheet.
- **Branches, one per line**: `name | address | city | region | country | tags`. The name exactly as the sheet's branch column has it. Region is the province, state or region. Country is two letters (CA, US, AU, NZ). Tags are optional, for choosing branches by district or city ("GTA", "east"). You can paste columns straight from a spreadsheet.
- **Sheets**: the link; the tab, if not the first; **Covers**, the branches that file holds (empty means every branch); **Connection**, only for a regional file with its own service account.
- **Column names**: only if the Test on a phone says it couldn't find them by their headings.

Press **Add the supplier**.

## Offer it to companies

On the supplier's page, under **Companies**:

1. Tick each company.
2. Choose its **Branches**: **All branches**, **By region**, **By tag** or **One by one**, and type the regions, tags or branch names under **Which**, separated by commas.
3. Choose **Its own branch**, the one said first when a technician's location isn't available.
4. Press **Save for every company**. One save covers them all.

To take a company off, untick it and save. Its phones get no new token from that moment.

A company that shows **Signed up before links could be sealed for it** needs its activation key replaced first, from its own page.

## On the phone

Technicians set nothing up. The company's suppliers arrive with its settings.

- **Settings** → **Field Assist** → **Supplier stock** shows each supplier, the company's branch and the last read. **Test** reads the list once and shows the columns it found.
- They ask in their own words: "Does Northside have QMX90-12?", "Who has a 45/5 capacitor?", "What does Eastgate have in flare nuts?"
- Answers name the distributor and say it's their list, not a hold. Branches that have the part come nearest first, with the distance. Without a distributor's name, every distributor is checked at once, and only the ones that list the part are mentioned.
- If the sheet can't be reached, the answer comes from the last copy and says when it was read.

A phone without a company adds distributors from their in-store QR code (next section). It can also take a pasted link: **Supplier stock** → **Supplier's name**, **Link to the sheet**, **Your branch**. A pasted link is marked as not checked.

## An in-store QR code for walk-in technicians

A distributor can put a QR code on its counter. Any technician with Avenkin scans it and has the distributor's stock list on their phone, with no company account and nothing to set up. It works only for a supplier read by its link, since anyone who scans the code can read the stock tab.

**Make the code.** On the supplier's page, under **In-store QR**, tick **accepts that anyone who scans the code can read its stock tab** and press **Make the in-store QR**. Then open the printable page: it shows the distributor's name, the code and the line "Scan with your iPhone camera to add Northside Supply's stock list to Avenkin". Print it for the counter.

**What the technician does.** They point the iPhone camera at the code and tap the banner. Avenkin opens on **Add Northside Supply's stock list?** with its branches. They can keep only the regions they work in, then tap **Add stock list**. Two other ways in:

- With the glasses: look at the code and say "Add this supplier", then say yes when asked.
- In the app: **Scan a supplier's code** on the Stock screen or in **Settings** → **Field Assist** → **Supplier stock**.

Without Avenkin installed, the code opens a small page with the App Store link. After installing, they scan again.

**Keeping it up to date.** The printed code never changes. When you edit the supplier (a new link, a new branch, its supplies line), phones pick up the change by themselves within a day. **Withdraw** removes the distributor from every phone that added it, at their next check, and tells the technician once. Take the printed code down too. You can make the code again later at the same address.

**Counts.** The section shows how many times phones fetched the list each day, for the last 30 days. It counts adding the list and the daily check a phone makes while it keeps it. Only the number per day is kept, nothing about the phone or the person, so you can tell the distributor roughly how much its list is used.

If a company doesn't want its technicians adding distributors from codes, ask us: it's a company setting we can switch off. Suppliers its technicians already added from a code then stop being read until it's switched back on.

## Good to know

- Prices are never read, even if the sheet has them.
- The technician's location is used on the phone to sort branches by distance, and never leaves it.
- A company can have up to ten distributors and twenty spreadsheets in all.
- Choosing branches for a company decides what the assistant says. Only separate spreadsheets, each shared apart, limit what a company's phones can read.
- Google limits how often one service account reads per minute. A pilot is far below it. Tell us before offering one distributor to many companies.
