# BusinessSuite MasterGST sandbox

Use an isolated BusinessSuite web/API environment with a synthetic organization and an issued synthetic INR invoice. Obtain sandbox credentials and allowed seller and recipient GSTINs from [MasterGST](https://mastergst.com/e-way-bill/e-way-bill-api.html). MasterGST documents a shared API host. The account and keys supplied for this exercise must be sandbox credentials.

Set these variables in the **backend process only**, using the staging secret manager or a private, ignored `backend/.env` for local development. Keep the file readable only by the operator and API service account. Restart the API after configuration changes.

```dotenv
MASTERGST_SANDBOX_ORGANIZATION_ID=
MASTERGST_SANDBOX_INVOICE_ID=
MASTERGST_SANDBOX_EMAIL=
MASTERGST_SANDBOX_USERNAME=
MASTERGST_SANDBOX_PASSWORD=
MASTERGST_SANDBOX_CLIENT_ID=
MASTERGST_SANDBOX_CLIENT_SECRET=
MASTERGST_SANDBOX_EGRESS_IP=
MASTERGST_SANDBOX_FROM_GSTIN=
MASTERGST_SANDBOX_TO_GSTIN=
MASTERGST_SANDBOX_PAYLOAD_FILE=
```

The email is the registered MasterGST email. The username and password are the sandbox API login. The client ID and secret come from the E-Way Bill Sandbox Keys tab. Use the egress IP registered or confirmed with MasterGST and the provider-assigned test GSTINs. Keep provider keys out of frontend variables, mobile build arguments, chat, and version control. Keep HTTP wire/debug logging disabled because MasterGST's documented authentication sends the sandbox password as a query parameter over HTTPS.

Point the payload setting to an absolute path to a private JSON file on the API host. Start with the provider's sandbox generation sample and set the synthetic ship-from and ship-to addresses, state and PIN codes, supply and transaction types, transport details, HSN and unit codes, quantities, taxable amounts, and tax split. Use one item per invoice line in invoice line ID order. BusinessSuite checks quantities and totals, and supplies the invoice number/date, configured GSTINs and totals. Use sandbox fixture data throughout.

Open the designated issued invoice, save its dispatch copy, then select **Generate MasterGST sandbox e-way bill**. Verify the displayed number in MasterGST. Use a separate synthetic invoice and update the backend configuration for a second independent run. A repeated request for a confirmed invoice returns the saved number. An unconfirmed submission blocks further attempts on that invoice until the operator has reconciled it with MasterGST.
