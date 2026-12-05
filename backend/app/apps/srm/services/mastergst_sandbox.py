"""MasterGST v1.03 integration for an explicitly designated synthetic invoice."""
import json
import re
from decimal import Decimal, InvalidOperation
from pathlib import Path

import requests
from fastapi import HTTPException

from app.core.config import settings

BASE_URL = "https://api.mastergst.com/ewaybillapi/v1.03"
GSTIN = re.compile(r"[0-9]{2}[A-Z0-9]{13}")


def enabled(invoice):
    return (
        invoice.organization_id is not None
        and invoice.organization_id == settings.MASTERGST_SANDBOX_ORGANIZATION_ID
        and invoice.id == settings.MASTERGST_SANDBOX_INVOICE_ID
        and all((
            settings.MASTERGST_SANDBOX_EMAIL, settings.MASTERGST_SANDBOX_USERNAME,
            settings.MASTERGST_SANDBOX_PASSWORD.get_secret_value(), settings.MASTERGST_SANDBOX_CLIENT_ID,
            settings.MASTERGST_SANDBOX_CLIENT_SECRET.get_secret_value(), settings.MASTERGST_SANDBOX_EGRESS_IP,
            settings.MASTERGST_SANDBOX_PAYLOAD_FILE,
        ))
        and bool(GSTIN.fullmatch(settings.MASTERGST_SANDBOX_FROM_GSTIN))
        and bool(GSTIN.fullmatch(settings.MASTERGST_SANDBOX_TO_GSTIN))
    )


def payload_for(invoice):
    if not enabled(invoice):
        raise HTTPException(409, "MasterGST sandbox is not configured for this test invoice")
    if invoice.currency != "INR" or not invoice.issue_date or not re.fullmatch(r"[A-Za-z0-9/-]{1,16}", invoice.invoice_number):
        raise HTTPException(422, "Use an issued INR sandbox invoice with a provider-compatible document number")
    try:
        payload = json.loads(Path(settings.MASTERGST_SANDBOX_PAYLOAD_FILE).read_text(encoding="utf-8"))
        if not isinstance(payload, dict):
            raise ValueError
        items = payload["itemList"]
        lines = sorted(invoice.lines, key=lambda line: line.id)
        if not lines or len(items) != len(lines):
            raise ValueError
        for item, line in zip(items, lines):
            if (Decimal(str(item["quantity"])) != line.quantity
                or Decimal(str(item["taxableAmount"])) != line.line_total - line.tax_amount):
                raise ValueError
        tax = sum(Decimal(str(payload.get(key, 0))) for key in (
            "cgstValue", "sgstValue", "igstValue", "cessValue", "cessNonAdvolValue",
        ))
        taxable = sum(Decimal(str(item["taxableAmount"])) for item in items)
        if tax != invoice.tax_amount or taxable + tax != invoice.total_amount:
            raise ValueError
    except (OSError, ValueError, KeyError, TypeError, InvalidOperation):
        raise HTTPException(422, "Sandbox fixture must match the invoice quantities, taxable values, and tax") from None
    return {
        **payload, "docType": "INV", "docNo": invoice.invoice_number,
        "docDate": invoice.issue_date.strftime("%d/%m/%Y"),
        "fromGstin": settings.MASTERGST_SANDBOX_FROM_GSTIN,
        "toGstin": settings.MASTERGST_SANDBOX_TO_GSTIN,
        "totalValue": float(taxable), "totInvValue": float(invoice.total_amount),
    }


def _request(method, path, headers, params, **kwargs):
    # The provider uses a password query parameter. Never propagate provider
    # exceptions, request URLs, headers, or raw responses to application logs.
    try:
        response = requests.request(
            method, BASE_URL + path, headers=headers, params=params,
            timeout=(5, 20), allow_redirects=False, **kwargs,
        )
        if response.status_code != 200:
            return None
        body = response.json()
        return body if isinstance(body, dict) and str(body.get("status_cd")) == "1" else None
    except (requests.RequestException, ValueError):
        return None


def authenticate():
    headers = {
        "ip_address": settings.MASTERGST_SANDBOX_EGRESS_IP,
        "client_id": settings.MASTERGST_SANDBOX_CLIENT_ID,
        "client_secret": settings.MASTERGST_SANDBOX_CLIENT_SECRET.get_secret_value(),
        "gstin": settings.MASTERGST_SANDBOX_FROM_GSTIN,
    }
    body = _request("GET", "/authenticate", headers, {
        "email": settings.MASTERGST_SANDBOX_EMAIL,
        "username": settings.MASTERGST_SANDBOX_USERNAME,
        "password": settings.MASTERGST_SANDBOX_PASSWORD.get_secret_value(),
    })
    if body is None:
        raise HTTPException(502, "MasterGST sandbox authentication failed. Check the server-side settings.")
    return headers


def submit(headers, payload):
    body = _request("POST", "/ewayapi/genewaybill", headers,
                    {"email": settings.MASTERGST_SANDBOX_EMAIL}, json=payload)
    data = body.get("data") if body else None
    if isinstance(data, str):
        try:
            data = json.loads(data)
        except ValueError:
            return None
    number = str(data.get("ewayBillNo", "")) if isinstance(data, dict) else ""
    return number if re.fullmatch(r"[0-9]{12}", number) else None
