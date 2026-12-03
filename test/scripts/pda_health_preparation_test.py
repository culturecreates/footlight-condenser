import datetime as dt
import pathlib
import sys
import unittest
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[2]/"script/qa"))
from prepare_pda_health_data import copy_value,dates,PastMarker,keep_statement
from audit_pda_cleanup_candidates import classify,console_rows,slug

class PdaHealthPreparationTest(unittest.TestCase):
    def test_unselected_reviewed_history_remains_required(self):
        self.assertTrue(keep_statement({"manual":"t","selected_individual":"f","status":"ok"},"Photo"))
        self.assertTrue(keep_statement({"manual":"t","selected_individual":"f","status":"missing"},"Dates"))
    def test_unselected_unreviewed_values_do_not_invent_requirements(self):
        self.assertFalse(keep_statement({"manual":"f","selected_individual":"f","status":"ok"},"Dates"))
    def test_selected_required_and_failed_optional_evidence_is_retained(self):
        for label,status in (("Dates","ok"),("Event type","problem")):
            self.assertTrue(keep_statement({"manual":"f","selected_individual":"t","status":status},label))
    def test_copy_escapes_and_null(self):
        self.assertIsNone(copy_value(r"\N"))
        self.assertEqual("line\nnext\tcolumn\\path",copy_value(r"line\nnext\tcolumn\\path"))
        self.assertEqual(r'["\u00e9"]',copy_value(r'["\\u00e9"]'))
    def test_encoded_console_slug(self):
        row=list(console_rows("Title\r\ndon-%C5%93uvre\r\n\r\n2027-09-04\t\r\n"))[0]
        self.assertEqual("don-œuvre",row["slug"])
        self.assertEqual(row["slug"],slug("https://www.placedesarts.com/evenement/don-%C5%93uvre"))
    def test_invalid_console_row_fails(self):
        with self.assertRaises(ValueError):list(console_rows("Title\nnot a slug\n2027-09-04"))
    def test_invalid_or_empty_dates_do_not_become_past_proof(self):
        for value in (None,"[]","bad",'["2026-02-30"]','[{"date":"2027-01-01"}]'):self.assertEqual([],dates(value))
        self.assertEqual([dt.date(2027,1,1)],dates('["2027-01-01T20:00:00-05:00"]'))
    def test_marker_container(self):
        for text in ('<html lang="fr"><footer data-tag="evenement_passe"></footer>','<html lang="fr"><div class="other"><span data-tag="evenement_passe"></span></div>'):
            parser=PastMarker();parser.feed(text);self.assertFalse(parser.past)
        parser=PastMarker();parser.feed('<html lang="fr-CA"><div class="info__wrapper"><span data-tag="evenement_passe"></span></div>')
        self.assertTrue(parser.past);self.assertEqual("fr",parser.language)
    def test_declarations_are_not_ownership(self):
        parser=PastMarker();parser.feed('<html lang="fr"><head><link rel="alternate" hreflang="en-ca" href="/en/event/concert"></head>')
        self.assertEqual([{"language":"en","url":"/en/event/concert"}],parser.alternates)
    def test_unique_positive_evidence(self):
        self.assertTrue(classify(matched=1,current=False,positive=True,uncertain_review=False,bilingual=False)[0].startswith("Safe to omit"))
    def test_current_overrides_marker(self):
        self.assertEqual("Retain as current",classify(matched=1,current=True,positive=True,uncertain_review=False,bilingual=False)[0])
    def test_no_marker_is_uncertain(self):
        self.assertTrue(classify(matched=1,current=False,positive=False,uncertain_review=False,bilingual=False)[0].startswith("Retain as historically ambiguous"))
    def test_missing_or_duplicated_owner(self):
        for count in (0,2):self.assertTrue(classify(matched=count,current=False,positive=True,uncertain_review=False,bilingual=False)[0].startswith("Retain as historically ambiguous"))
    def test_protected_review_or_bilingual_identity(self):
        for review,bilingual in ((True,False),(False,True)):self.assertTrue(classify(matched=1,current=False,positive=True,uncertain_review=review,bilingual=bilingual)[0].startswith("Retain as historically ambiguous"))

if __name__=="__main__":unittest.main()
