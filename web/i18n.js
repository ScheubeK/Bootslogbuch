/* global window, document, NodeFilter */
(function () {
  const english = {
    'Jede Fahrt festgehalten.': 'Every trip recorded.',
    'Melde dich mit deinem Google-Konto an.': 'Sign in with your Google account.',
    'Melde dich mit deiner E-Mail-Adresse und deinem Passwort an.': 'Sign in with your email address and password.',
    'Erstelle hier dein Konto. Falls du eingeladen wurdest, verwende die E-Mail-Adresse deiner Crew-Einladung.': 'Create your account here. If you were invited, use the email address from your crew invitation.',
    'Informationen über Bootslogbuch sowie Datenschutz und Nutzungsbedingungen.': 'Information about Bootslogbuch, privacy and terms of service.',
    'Mit Google anmelden': 'Sign in with Google', 'oder': 'or', 'Mit E-Mail anmelden': 'Sign in with email',
    'E-Mail-Adresse': 'Email address', 'Passwort': 'Password', 'Anmelden': 'Sign in', 'Neu bei Bootslogbuch?': 'New to Bootslogbuch?',
    'Hier Konto einrichten': 'Create an account', 'Passwort einrichten / vergessen': 'Set / reset password', 'Zurück zur Anmeldung': 'Back to sign in',
    'About & Rechtliches': 'About & legal', 'Bedienungsanleitung': 'User guide', 'About Bootslogbuch': 'About Bootslogbuch',
    'Datenschutz': 'Privacy', 'Datenschutzerklärung': 'Privacy policy', 'Nutzungsbedingungen': 'Terms of service',
    'Willkommen an Bord': 'Welcome aboard', 'Bootsname': 'Boat name', 'Boot anlegen': 'Create boat',
    'Ausflüge': 'Trips', 'Ausflug': 'Trip', 'Kalender': 'Calendar', 'Dashboard': 'Dashboard', 'Kosten': 'Costs', 'Settings': 'Settings', 'Ausflug erfassen': 'Add trip', 'Aktuelles Wetter': 'Current weather', 'Ausflugsansicht': 'Trip view', 'Skipper': 'Skipper', 'Skipper & Ausflüge': 'Skipper & trips', 'Ohne Skipper': 'No skipper', 'Noch keine Ausflüge in diesem Jahr.': 'No trips this year yet.', 'Nickname': 'Nickname', 'Nickname (optional)': 'Nickname (optional)', 'Nur der Kapitän kann Nicknames verwalten.': 'Only the captain can manage nicknames.', 'Nickname konnte nicht gespeichert werden.': 'Could not save nickname.', 'Nickname gespeichert.': 'Nickname saved.',
    'Jahresübersicht': 'Annual overview', 'Saisonrückblick': 'Season review', 'Ansehen': 'View', 'Kosten nach Kategorie': 'Costs by category',
    'Kostenentwicklung': 'Cost trend', 'Alle Jahre': 'All years', 'Live-Tracking': 'Live tracking', 'Bereit zum Ablegen…': 'Ready to depart…',
    'Ausflug starten': 'Start trip', 'Neue Ausgabe erfassen': 'Add expense', 'Übersicht': 'Overview', 'Kosten teilen': 'Split costs',
    'Start': 'Start', 'Ende': 'End', 'Motor Start': 'Engine start', 'Motor Ende': 'Engine end', 'Wetter': 'Weather',
    'Lufttemperatur °C': 'Air temperature °C', 'Lufttemperatur': 'Air temperature', 'Wind km/h': 'Wind km/h', 'Wind': 'Wind', 'Wassertemperatur °C': 'Water temperature °C', 'Wassertemperatur': 'Water temperature', 'Tiefe': 'depth', 'modelliert': 'modelled', 'Datenstand': 'Data as of', 'Abgerufen am': 'Retrieved', 'Aktualisieren': 'Refresh', 'Aktualisieren…': 'Refreshing…', 'Aktuelle Wetterdaten werden geladen…': 'Loading current weather data…', 'Einzelne Werte sind momentan nicht verfügbar.': 'Some values are currently unavailable.', 'Wetterdaten konnten nicht geladen werden.': 'Weather data could not be loaded.', 'Wassertemperatur konnte nicht geladen werden.': 'Water temperature could not be loaded.', 'Lädt…': 'Loading…',
    'Bemerkungen': 'Notes', 'Bemerkung': 'Note', 'optional': 'optional', 'Speichern': 'Save', 'Abbrechen': 'Cancel', 'Schliessen': 'Close', 'Schließen': 'Close', 'Bearbeiten': 'Edit', 'Löschen': 'Delete',
    'Datum': 'Date', 'Kategorie': 'Category', 'Beschreibung': 'Description', 'Betrag (CHF)': 'Amount (CHF)',
    'Liter': 'Litres', 'Preis/Liter': 'Price/litre', 'Diese Kosten teilen': 'Split this cost', 'Bezahlt von': 'Paid by',
    'Kostenposten': 'Expense', 'Bemerkung': 'Note', 'Ausgleich speichern': 'Save settlement', 'Wird gespeichert…': 'Saving…',
    'Beteiligt an diesen Kosten': 'Included in this cost', 'Kostenbeteiligte': 'Cost participants', 'Kostenbeteiligte speichern': 'Save cost participants', 'Saldo': 'Balance',
    'Vorgeschlagener Ausgleich': 'Suggested settlement', 'Ausgleich buchen': 'Record settlement', 'Ausgleichszahlungen': 'Settlements',
    'Kosten teilen wird nach der Supabase-Migration verfügbar.': 'Cost sharing will be available after the Supabase migration.', 'Der Kalender wird nach der Supabase-Migration verfügbar.': 'The calendar will be available after the Supabase migration.', 'Boot reservieren': 'Reserve boat', 'Reservierung speichern': 'Save reservation', 'Reservierung bearbeiten': 'Edit reservation', 'Reservierung gespeichert.': 'Reservation saved.', 'Reservierung aktualisiert.': 'Reservation updated.', 'Reservierung gelöscht.': 'Reservation deleted.', 'Reservierungen': 'Reservations', 'Reservierungen am': 'Reservations on', 'Keine Reservierungen an diesem Tag.': 'No reservations on this day.', 'Reservierung für diesen Tag erfassen': 'Create reservation for this day', 'Noch keine eigenen Reservierungen.': 'No reservations of your own yet.', 'Ganztägig': 'All day', 'Startzeit': 'Start time', 'Endzeit': 'End time', 'Von': 'From', 'Bis': 'To', 'Mo': 'Mon', 'Di': 'Tue', 'Mi': 'Wed', 'Do': 'Thu', 'Fr': 'Fri', 'Sa': 'Sat', 'So': 'Sun', 'Zeitlich überschneidende Reservierungen sind nicht möglich.': 'Overlapping reservations are not possible.', 'Dieser Zeitraum ist bereits reserviert.': 'This time period is already reserved.', 'Das Ende der Reservierung muss nach dem Start liegen.': 'The reservation end must be after its start.', 'Reservierung konnte nicht gespeichert werden.': 'Reservation could not be saved.', 'Reservierung konnte nicht gelöscht werden.': 'Reservation could not be deleted.', 'Diese Reservierung wirklich löschen?': 'Really delete this reservation?', 'Unbekannte Person': 'Unknown person', 'Wird gespeichert…': 'Saving…', 'Vorheriger Monat': 'Previous month', 'Nächster Monat': 'Next month',
    'Diese Personen werden bei neuen geteilten Kosten standardmässig berücksichtigt. Bestehende Abrechnungen bleiben unverändert.': 'These people are included by default in new shared costs. Existing settlements remain unchanged.',
    'Die Kostenbeteiligten werden vom Kapitän verwaltet. Bestehende Abrechnungen bleiben unverändert.': 'Cost participants are managed by the captain. Existing settlements remain unchanged.',
    'Noch keine Bootsmitglieder vorhanden.': 'No boat members yet.', 'Gemeinsame Kosten': 'Shared costs', 'Erhält': 'Receives', 'Zahlt': 'Pays', 'Ausgeglichen': 'Settled', 'Anteil': 'Share', 'bezahlt': 'paid',
    'Lege zuerst die Kostenbeteiligten fest.': 'First select the cost participants.', 'Übernehmen': 'Use', 'Noch keine Ausgleichszahlungen in diesem Jahr.': 'No settlements recorded this year.',
    'Die Vorschläge gleichen die offenen Salden möglichst einfach aus.': 'These suggestions settle outstanding balances as simply as possible.',
    'Von': 'From', 'An': 'To', 'Crew': 'Crew', 'Crew einladen': 'Invite crew', 'Einladen': 'Invite', 'Entfernen': 'Remove',
    'Wetterort & See': 'Weather location & lake', 'Wetterort': 'Weather location', 'See für Wassertemperatur': 'Lake for water temperature',
    'Dashboard anpassen': 'Customize dashboard', 'Standard': 'Default', 'Daten Export & Import': 'Data export & import',
    'Excel-Sicherung herunterladen': 'Download Excel backup', 'Excel-Sicherung importieren': 'Import Excel backup', 'Daten löschen': 'Delete data',
    'Kapitän': 'Captain', 'Treibstoff': 'Fuel', 'Versicherungen': 'Insurance', 'Steuern': 'Taxes', 'Bootsplatz': 'Mooring', 'Unterhalt': 'Maintenance',
    'Ausflüge filtern': 'Filter trips', 'Zurücksetzen': 'Reset', 'Alle Wetter': 'All weather', 'Details': 'Details',
    'Ausflug läuft…': 'Trip in progress…', 'Ausflug beenden und speichern…': 'Finish and save trip…',
    'Kosten Total': 'Total costs', 'Motorstunden': 'Engine hours', 'Zeit auf See': 'Time on water', 'Weinkonsum': 'Wine consumption',
    'Treibstoffverbrauch': 'Fuel consumption', 'Ø Ausflugsdauer': 'Average trip duration', 'Highlights': 'Highlights',
    'Erste Fahrt': 'First trip', 'Letzte Fahrt': 'Last trip', 'Längster Ausflug': 'Longest trip', 'Wärmstes Wasser': 'Warmest water',
    'Kältestes Wasser': 'Coldest water', 'Wärmster Tag': 'Warmest day', 'Stärkster Wind': 'Strongest wind',
    'Kosten / Motorstunde': 'Costs / engine hour', 'Kosten / Ausflug': 'Costs / trip', 'Treibstoff verbraucht': 'Fuel used',
    'Treibstoff / Motorstunde': 'Fuel / engine hour', 'Kosten / Seestunde': 'Costs / hour on water',
    'Für neue Ausflüge werden Wetterdaten und die Wassertemperatur automatisch übernommen.': 'Weather data and water temperature are automatically suggested for new trips.',
    'Exportiert alle Ausflüge, Kosten, Reservierungen und – falls verwendet – die Kostenaufteilung dieses Boots in eine Excel-Datei. Ein Import fügt die enthaltenen Daten diesem Boot hinzu.': 'Exports all trips, costs, reservations and, if used, cost sharing for this boat to an Excel file. An import adds the included data to this boat.',
    'Löscht Ausflüge, Kosten, Ausgleichszahlungen und Reservierungen eines Jahres oder des ganzen Boots. Boot, Crew, Kostenbeteiligte und Wetterort bleiben bestehen.': 'Deletes trips, costs, settlements and reservations for one year or the entire boat. The boat, crew, cost participants and weather location remain.',
    'Für neue Ausflüge werden Wetter, Temperatur und Wind automatisch übernommen.': 'Weather, temperature and wind are automatically suggested for new trips.',
    'Klar': 'Clear', 'Meist klar': 'Mostly clear', 'Teilweise bewölkt': 'Partly cloudy', 'Bedeckt': 'Overcast', 'Neblig': 'Foggy', 'Reifnebel': 'Rime fog', 'Leichter Nieselregen': 'Light drizzle', 'Nieselregen': 'Drizzle', 'Starker Nieselregen': 'Heavy drizzle', 'Gefrierender Nieselregen': 'Freezing drizzle', 'Starker gefrierender Nieselregen': 'Heavy freezing drizzle', 'Leichter Regen': 'Light rain', 'Regen': 'Rain', 'Starker Regen': 'Heavy rain', 'Gefrierender Regen': 'Freezing rain', 'Starker gefrierender Regen': 'Heavy freezing rain', 'Leichter Schneefall': 'Light snowfall', 'Schneefall': 'Snowfall', 'Starker Schneefall': 'Heavy snowfall', 'Schneekörner': 'Snow grains', 'Regenschauer': 'Rain showers', 'Starke Regenschauer': 'Heavy rain showers', 'Heftige Regenschauer': 'Violent rain showers', 'Schneeschauer': 'Snow showers', 'Starke Schneeschauer': 'Heavy snow showers', 'Gewitter': 'Thunderstorm', 'Gewitter mit Hagel': 'Thunderstorm with hail', 'Starkes Gewitter mit Hagel': 'Severe thunderstorm with hail', 'Unbekannt': 'Unknown',
    'Vierwaldstättersee – Kreuztrichter / Vitznauerbecken': 'Lake Lucerne – Kreuztrichter / Vitznau Basin', 'Zugersee': 'Lake Zug', 'Walensee': 'Lake Walen', 'Zürichsee – Obersee': 'Lake Zurich – Upper Lake', 'Zürichsee – Untersee': 'Lake Zurich – Lower Lake', 'Thunersee': 'Lake Thun', 'Brienzersee': 'Lake Brienz', 'Bodensee – Obersee': 'Lake Constance – Upper Lake', 'Bodensee – Untersee': 'Lake Constance – Lower Lake', 'Genfersee': 'Lake Geneva', 'Lago Maggiore': 'Lake Maggiore', 'Luganersee – Nordbecken': 'Lake Lugano – Northern Basin', 'Luganersee – Südbecken': 'Lake Lugano – Southern Basin',
    'Crewmitglied': 'Crew member', 'Offene Einladungen': 'Open invitations', 'Einladungslink kopieren': 'Copy invitation link', 'Zurückziehen': 'Revoke',
    'Sprache': 'Language', 'Deutsch': 'German', 'Englisch': 'English', 'name@beispiel.ch': 'name@example.com'
  };
  const attributes = ['placeholder', 'aria-label', 'title'];
  function translated(value, locale) {
    if (locale !== 'en') return value;
    const leading = value.match(/^\s*/)[0]; const trailing = value.match(/\s*$/)[0];
    const core = value.trim();
    return Object.prototype.hasOwnProperty.call(english, core) ? `${leading}${english[core]}${trailing}` : value;
  }
  function localize(root, locale) {
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    const nodes = []; while (walker.nextNode()) nodes.push(walker.currentNode);
    nodes.forEach(node => { if (!node.parentElement || ['SCRIPT', 'STYLE'].includes(node.parentElement.tagName)) return; node.__bootslogbuchGerman ??= node.nodeValue; node.nodeValue = translated(node.__bootslogbuchGerman, locale); });
    root.querySelectorAll?.('*').forEach(element => attributes.forEach(attribute => {
      if (!element.hasAttribute(attribute)) return;
      element.__bootslogbuchGermanAttributes ??= {};
      element.__bootslogbuchGermanAttributes[attribute] ??= element.getAttribute(attribute);
      element.setAttribute(attribute, translated(element.__bootslogbuchGermanAttributes[attribute], locale));
    }));
  }
  window.BootslogbuchI18n = { localize, english };
}());
