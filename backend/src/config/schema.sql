-- Run once against the database before starting the API.
-- One login table for everyone: SUPERADMIN (Vengurla Tech, lodge_id NULL)
-- and lodge staff (OWNER / RECEPTION / KITCHEN, scoped to lodge_id).

IF OBJECT_ID('dbo.lodges', 'U') IS NULL
CREATE TABLE dbo.lodges (
    id                     BIGINT IDENTITY(1,1) PRIMARY KEY,
    name                   NVARCHAR(200) NOT NULL,
    slug                   NVARCHAR(200) COLLATE Latin1_General_BIN2 NOT NULL UNIQUE,
    phone                  NVARCHAR(20) NULL,
    whatsapp_number        NVARCHAR(20) NULL,
    address                NVARCHAR(500) NULL,
    -- The masthead in Devanagari, as the property wrote it — the bill prints
    -- these when its language toggle is set to Marathi, falling back to the
    -- English fields when empty. See migration 002.
    name_mr                NVARCHAR(200) NULL,
    address_mr             NVARCHAR(500) NULL,
    city                   NVARCHAR(100) NULL,
    state                  NVARCHAR(100) NULL,
    checkin_mode           NVARCHAR(20) NOT NULL DEFAULT 'HOUR_24'
        CONSTRAINT ck_lodges_checkin_mode CHECK (checkin_mode IN ('HOUR_24', 'NIGHT_BASED', 'CYCLE', 'HYBRID')),
    is_gst_registered      BIT NOT NULL DEFAULT 0,
    gstin                  NVARCHAR(15) NULL,
    is_specified_premises  BIT NOT NULL DEFAULT 0,
    is_active              BIT NOT NULL DEFAULT 1,
    created_at             DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

-- Single login table. SUPERADMIN rows have lodge_id = NULL (Vengurla
-- Tech isn't scoped to one property). Every other role must have one.
IF OBJECT_ID('dbo.users', 'U') IS NULL
CREATE TABLE dbo.users (
    id                  BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id            BIGINT NULL REFERENCES dbo.lodges(id),
    name                NVARCHAR(200) NOT NULL,
    email               NVARCHAR(255) NULL,
    phone               NVARCHAR(20) NOT NULL,
    password_hash       NVARCHAR(255) NOT NULL,
    role                NVARCHAR(20) NOT NULL DEFAULT 'OWNER'
        CONSTRAINT ck_users_role CHECK (role IN ('SUPERADMIN', 'OWNER', 'RECEPTION', 'KITCHEN')),
    is_active           BIT NOT NULL DEFAULT 1,
    created_at          DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT ck_users_lodge_scope CHECK (
        (role = 'SUPERADMIN' AND lodge_id IS NULL) OR
        (role <> 'SUPERADMIN' AND lodge_id IS NOT NULL)
    )
);

-- The flat rate/category-as-text version of dbo.rooms shipped for a few
-- minutes with zero real rows in it. Replaced by the category + feature
-- price-chart model below before anyone used it, so a clean drop is safe.
IF OBJECT_ID('dbo.rooms', 'U') IS NOT NULL AND COL_LENGTH('dbo.rooms', 'category_id') IS NULL
    DROP TABLE dbo.rooms;

-- A category is the room "shape" (Standard, Deluxe, ...). Its base_price is
-- the price of the cheapest version of that room — the price chart adds
-- feature amounts on top of this to compute each room's price live.
IF OBJECT_ID('dbo.room_categories', 'U') IS NULL
CREATE TABLE dbo.room_categories (
    id           BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id     BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name         NVARCHAR(100) NOT NULL,
    base_price   DECIMAL(10,2) NOT NULL,
    is_active    BIT NOT NULL DEFAULT 1,
    -- Optional tape chart display order. NULL sorts after ordered categories,
    -- by id (creation order) — leaving it blank means "add to the end".
    tape_order   INT NULL,
    created_at   DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_categories_lodge_name UNIQUE (lodge_id, name)
);

-- A feature is any priced characteristic a room can have (sea facing,
-- attached bathroom, balcony, ...). Each carries the amount it adds to
-- the category's base price on the chart.
IF OBJECT_ID('dbo.features', 'U') IS NULL
CREATE TABLE dbo.features (
    id           BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id     BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name         NVARCHAR(100) NOT NULL,
    price_delta  DECIMAL(10,2) NOT NULL DEFAULT 0,
    is_active    BIT NOT NULL DEFAULT 1,
    created_at   DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_features_lodge_name UNIQUE (lodge_id, name)
);

-- billing_side (GST/NON_GST) is decided at billing time, per booking —
-- not stored on the room. AC is represented as a priced feature
-- (dbo.features), not a flag on the room. There is no fixed-price/pin
-- override — every room is always priced by the category+features+season
-- formula.
IF OBJECT_ID('dbo.rooms', 'U') IS NULL
CREATE TABLE dbo.rooms (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    room_number    NVARCHAR(20) NOT NULL,
    category_id    BIGINT NOT NULL REFERENCES dbo.room_categories(id),
    floor          NVARCHAR(20) NULL,
    bed_size       NVARCHAR(10) NULL
        CONSTRAINT ck_rooms_bed_size CHECK (bed_size IN ('SINGLE', 'DOUBLE', 'QUEEN', 'KING')),
    bathroom_type  NVARCHAR(10) NULL
        CONSTRAINT ck_rooms_bathroom_type CHECK (bathroom_type IN ('ATTACHED', 'COMMON')),
    max_occupancy  INT NULL
        CONSTRAINT ck_rooms_max_occupancy CHECK (max_occupancy IS NULL OR max_occupancy > 0),
    description    NVARCHAR(200) NULL,
    is_active      BIT NOT NULL DEFAULT 1,
    created_at     DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_rooms_lodge_number UNIQUE (lodge_id, room_number)
);

-- description — a short free-text note about the room, added after
-- dbo.rooms already existed live. No CHECK/DEFAULT, so a plain ADD is safe.
IF OBJECT_ID('dbo.rooms', 'U') IS NOT NULL AND COL_LENGTH('dbo.rooms', 'description') IS NULL
    ALTER TABLE dbo.rooms ADD description NVARCHAR(200) NULL;

-- fixed_price (the pin-a-price override) removed — no DEFAULT/CHECK on
-- this column, so a plain DROP COLUMN is safe unlike the billing_side/
-- is_ac_capable migrations above it.
IF OBJECT_ID('dbo.rooms', 'U') IS NOT NULL AND COL_LENGTH('dbo.rooms', 'fixed_price') IS NOT NULL
    ALTER TABLE dbo.rooms DROP COLUMN fixed_price;

-- bed_size / bathroom_type — descriptive only, no price impact, added
-- after dbo.rooms already existed live. EXEC(...) forces each ALTER into
-- its own sub-batch — otherwise "ADD CONSTRAINT ... CHECK (bed_size ...)"
-- fails to parse in the same batch as the ADD COLUMN just before it.
IF OBJECT_ID('dbo.rooms', 'U') IS NOT NULL AND COL_LENGTH('dbo.rooms', 'bed_size') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.rooms ADD bed_size NVARCHAR(10) NULL');
    EXEC('ALTER TABLE dbo.rooms ADD CONSTRAINT ck_rooms_bed_size CHECK (bed_size IN (''SINGLE'', ''DOUBLE'', ''QUEEN'', ''KING''))');
END

IF OBJECT_ID('dbo.rooms', 'U') IS NOT NULL AND COL_LENGTH('dbo.rooms', 'bathroom_type') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.rooms ADD bathroom_type NVARCHAR(10) NULL');
    EXEC('ALTER TABLE dbo.rooms ADD CONSTRAINT ck_rooms_bathroom_type CHECK (bathroom_type IN (''ATTACHED'', ''COMMON''))');
END

-- max_occupancy — how many guests a room sleeps, added after dbo.rooms
-- already existed live, same EXEC sub-batch pattern as bed_size/bathroom_type.
IF OBJECT_ID('dbo.rooms', 'U') IS NOT NULL AND COL_LENGTH('dbo.rooms', 'max_occupancy') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.rooms ADD max_occupancy INT NULL');
    EXEC('ALTER TABLE dbo.rooms ADD CONSTRAINT ck_rooms_max_occupancy CHECK (max_occupancy IS NULL OR max_occupancy > 0)');
END

-- Dropping a column with a DEFAULT (and, for billing_side, a CHECK) needs
-- their auto-generated constraint names looked up first — SQL Server names
-- them like DF__rooms__billing_s__<hash>, not something we can hardcode.
DECLARE @dropConstraintName NVARCHAR(200), @dropConstraintSql NVARCHAR(500);

-- billing_side moved off dbo.rooms — it's decided at billing time now.
IF OBJECT_ID('dbo.rooms', 'U') IS NOT NULL AND COL_LENGTH('dbo.rooms', 'billing_side') IS NOT NULL
BEGIN
    SELECT @dropConstraintName = dc.name
    FROM sys.default_constraints dc
    JOIN sys.columns c ON c.object_id = dc.parent_object_id AND c.column_id = dc.parent_column_id
    WHERE dc.parent_object_id = OBJECT_ID('dbo.rooms') AND c.name = 'billing_side';
    IF @dropConstraintName IS NOT NULL
    BEGIN
        SET @dropConstraintSql = 'ALTER TABLE dbo.rooms DROP CONSTRAINT ' + QUOTENAME(@dropConstraintName);
        EXEC sp_executesql @dropConstraintSql;
    END

    SELECT @dropConstraintName = cc.name
    FROM sys.check_constraints cc
    JOIN sys.columns c ON c.object_id = cc.parent_object_id AND c.column_id = cc.parent_column_id
    WHERE cc.parent_object_id = OBJECT_ID('dbo.rooms') AND c.name = 'billing_side';
    IF @dropConstraintName IS NOT NULL
    BEGIN
        SET @dropConstraintSql = 'ALTER TABLE dbo.rooms DROP CONSTRAINT ' + QUOTENAME(@dropConstraintName);
        EXEC sp_executesql @dropConstraintSql;
    END

    ALTER TABLE dbo.rooms DROP COLUMN billing_side;
END

-- is_ac_capable moved off dbo.rooms — AC is already represented as a
-- priced feature via dbo.features / dbo.room_features.
IF OBJECT_ID('dbo.rooms', 'U') IS NOT NULL AND COL_LENGTH('dbo.rooms', 'is_ac_capable') IS NOT NULL
BEGIN
    SELECT @dropConstraintName = dc.name
    FROM sys.default_constraints dc
    JOIN sys.columns c ON c.object_id = dc.parent_object_id AND c.column_id = dc.parent_column_id
    WHERE dc.parent_object_id = OBJECT_ID('dbo.rooms') AND c.name = 'is_ac_capable';
    IF @dropConstraintName IS NOT NULL
    BEGIN
        SET @dropConstraintSql = 'ALTER TABLE dbo.rooms DROP CONSTRAINT ' + QUOTENAME(@dropConstraintName);
        EXEC sp_executesql @dropConstraintSql;
    END

    ALTER TABLE dbo.rooms DROP COLUMN is_ac_capable;
END

IF OBJECT_ID('dbo.room_features', 'U') IS NULL
CREATE TABLE dbo.room_features (
    room_id     BIGINT NOT NULL REFERENCES dbo.rooms(id),
    feature_id  BIGINT NOT NULL REFERENCES dbo.features(id),
    CONSTRAINT pk_room_features PRIMARY KEY (room_id, feature_id)
);

-- Room photos — a small ordered gallery per room. Filenames point into
-- uploads/room-images, served from a public static mount (unlike guest ID
-- proofs, a room photo isn't sensitive, so it skips the authenticated-route
-- pattern those use).
IF OBJECT_ID('dbo.room_images', 'U') IS NULL
CREATE TABLE dbo.room_images (
    id          BIGINT IDENTITY(1,1) PRIMARY KEY,
    room_id     BIGINT NOT NULL REFERENCES dbo.rooms(id),
    filename    NVARCHAR(255) NOT NULL,
    sort_order  INT NOT NULL DEFAULT 0,
    created_at  DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

IF NOT EXISTS (
    SELECT 1 FROM sys.indexes WHERE name = 'ix_room_images_room' AND object_id = OBJECT_ID('dbo.room_images')
)
    CREATE INDEX ix_room_images_room ON dbo.room_images(room_id);

-- A switchable charge is a variable, per-night charge (AC, extra bed) —
-- unlike dbo.features, which is constant and always priced in, a room only
-- has the *capability* for a switchable charge here. Whether it actually
-- applies on a given night is a booking-time decision (not built yet).
IF OBJECT_ID('dbo.switchable_charges', 'U') IS NULL
CREATE TABLE dbo.switchable_charges (
    id                BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id          BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name              NVARCHAR(100) NOT NULL,
    charge_per_night  DECIMAL(10,2) NOT NULL,
    is_active         BIT NOT NULL DEFAULT 1,
    created_at        DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_switchable_charges_lodge_name UNIQUE (lodge_id, name)
);

-- is_counter — whether this extra is taken in counts or is simply on or off.
-- An extra bed is counted (a party of five takes three of them); AC is not,
-- it is on or it isn't. It exists so the booking form knows which extras to
-- put a count box beside, and is not something an owner configures — no
-- screen shows or sets it.
IF OBJECT_ID('dbo.switchable_charges', 'U') IS NOT NULL
   AND COL_LENGTH('dbo.switchable_charges', 'is_counter') IS NULL
    EXEC('ALTER TABLE dbo.switchable_charges ADD is_counter BIT NOT NULL
          CONSTRAINT df_switchable_charges_is_counter DEFAULT 0');

-- exclusive_group was added briefly and then dropped in favour of
-- hidden_when_charge_id below; removed here wherever it already exists.
IF COL_LENGTH('dbo.switchable_charges', 'exclusive_group') IS NOT NULL
    EXEC('ALTER TABLE dbo.switchable_charges DROP COLUMN exclusive_group');

-- hidden_when_charge_id — this extra is not offered while the extra it points
-- at is on the booking (one-way). NULL means never.
IF OBJECT_ID('dbo.switchable_charges', 'U') IS NOT NULL
   AND COL_LENGTH('dbo.switchable_charges', 'hidden_when_charge_id') IS NULL
    EXEC('ALTER TABLE dbo.switchable_charges ADD hidden_when_charge_id BIGINT NULL');

-- The Extra bed rows themselves are seeded further down, after the migration
-- that adds lodges.has_rooms — the seed reads that column, and this file runs
-- top to bottom as one batch.

-- Which rooms are capable of which switchable charge (e.g. only rooms with
-- an AC unit can ever have the AC charge switched on).
IF OBJECT_ID('dbo.room_switchable_charges', 'U') IS NULL
CREATE TABLE dbo.room_switchable_charges (
    room_id    BIGINT NOT NULL REFERENCES dbo.rooms(id),
    charge_id  BIGINT NOT NULL REFERENCES dbo.switchable_charges(id),
    CONSTRAINT pk_room_switchable_charges PRIMARY KEY (room_id, charge_id)
);

-- A season is a calendar date range with a percentage adjustment applied
-- on top of a room's price for stays that fall inside it (festivals,
-- weekends the owner paints in manually).
IF OBJECT_ID('dbo.seasons', 'U') IS NULL
CREATE TABLE dbo.seasons (
    id                  BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id            BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name                NVARCHAR(100) NOT NULL,
    start_date          DATE NOT NULL,
    end_date            DATE NOT NULL,
    adjustment_percent  DECIMAL(6,2) NOT NULL,
    is_active           BIT NOT NULL DEFAULT 1,
    created_at          DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT ck_seasons_dates CHECK (end_date >= start_date)
);

-- A booking is a single room reserved for a guest over a date range.
-- total_price is a snapshot taken from the pricing engine at creation time —
-- it does not drift if categories/features/seasons change afterward.
-- check_out_date is exclusive (the last occupied night is check_out_date - 1),
-- same convention as the pricing simulator's per-date lookup.
IF OBJECT_ID('dbo.bookings', 'U') IS NULL
CREATE TABLE dbo.bookings (
    id                      BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id                BIGINT NOT NULL REFERENCES dbo.lodges(id),
    room_id                 BIGINT NOT NULL REFERENCES dbo.rooms(id),
    guest_name              NVARCHAR(200) NOT NULL,
    guest_phone             NVARCHAR(20) NOT NULL,
    num_guests              INT NOT NULL DEFAULT 1 CHECK (num_guests >= 1),
    id_proof_type           NVARCHAR(30) NULL,
    id_proof_document       NVARCHAR(255) NULL,
    check_in_date           DATE NOT NULL,
    check_out_date          DATE NOT NULL,
    total_price             DECIMAL(10,2) NOT NULL,
    status                  NVARCHAR(20) NOT NULL DEFAULT 'BOOKED'
        CONSTRAINT ck_bookings_status CHECK (status IN ('BOOKED', 'CHECKED_IN', 'CHECKED_OUT', 'CANCELLED')),
    actual_check_in_at      DATETIMEOFFSET NULL,
    actual_check_out_at     DATETIMEOFFSET NULL,
    advance_amount          DECIMAL(10,2) NULL,
    advance_payment_method  NVARCHAR(20) NULL
        CONSTRAINT ck_bookings_payment_method CHECK (advance_payment_method IN ('CASH', 'UPI', 'CARD')),
    created_by              BIGINT NULL REFERENCES dbo.users(id),
    created_at              DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT ck_bookings_dates CHECK (check_out_date > check_in_date)
);

-- Speeds up the overlap check (room_id + date range) run on every new
-- booking, and the tape chart's per-room date-range query.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_bookings_room_dates' AND object_id = OBJECT_ID('dbo.bookings'))
CREATE INDEX ix_bookings_room_dates ON dbo.bookings(room_id, check_in_date, check_out_date);

-- Which switchable charges (AC, extra bed) were switched on for this
-- booking's stay — applied flat per night across the whole stay, same as
-- the pricing simulator's chargeIds handling.
IF OBJECT_ID('dbo.booking_switchable_charges', 'U') IS NULL
CREATE TABLE dbo.booking_switchable_charges (
    booking_id  BIGINT NOT NULL REFERENCES dbo.bookings(id),
    charge_id   BIGINT NOT NULL REFERENCES dbo.switchable_charges(id),
    CONSTRAINT pk_booking_switchable_charges PRIMARY KEY (booking_id, charge_id)
);

-- quantity — switchable_charges.charge_per_night is the price of ONE of the
-- thing (one extra bed), and this is how many of it the guest took. Three
-- extra beds at ₹100 is ₹300 a night, one row, quantity 3 — not three rows,
-- which the primary key forbids anyway. DEFAULT 1 makes every extra already
-- on a booking mean exactly what it meant before this column existed.
IF OBJECT_ID('dbo.booking_switchable_charges', 'U') IS NOT NULL
   AND COL_LENGTH('dbo.booking_switchable_charges', 'quantity') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.booking_switchable_charges ADD quantity INT NOT NULL
          CONSTRAINT df_booking_switchable_charges_quantity DEFAULT 1');
    EXEC('ALTER TABLE dbo.booking_switchable_charges ADD CONSTRAINT ck_booking_switchable_charges_quantity
          CHECK (quantity >= 1)');
END

-- vehicle_number moved off dbo.bookings — a booking can now have zero or
-- more vehicles, so it lives in its own table. No DEFAULT/CHECK on
-- vehicle_number, so a plain DROP COLUMN is safe, same as fixed_price above.
IF OBJECT_ID('dbo.bookings', 'U') IS NOT NULL AND COL_LENGTH('dbo.bookings', 'vehicle_number') IS NOT NULL
    ALTER TABLE dbo.bookings DROP COLUMN vehicle_number;

IF OBJECT_ID('dbo.booking_vehicles', 'U') IS NULL
CREATE TABLE dbo.booking_vehicles (
    id              BIGINT IDENTITY(1,1) PRIMARY KEY,
    booking_id      BIGINT NOT NULL REFERENCES dbo.bookings(id),
    vehicle_number  NVARCHAR(20) NOT NULL,
    vehicle_type    NVARCHAR(20) NULL
        CONSTRAINT ck_booking_vehicles_type
        CHECK (vehicle_type IS NULL OR vehicle_type IN ('TWO_WHEELER', 'FOUR_WHEELER', 'TRAVELLER', 'BUS'))
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_booking_vehicles_booking' AND object_id = OBJECT_ID('dbo.booking_vehicles'))
CREATE INDEX ix_booking_vehicles_booking ON dbo.booking_vehicles(booking_id);

-- vehicle_type — reception now picks what pulled up, because "how many cars
-- do we need to park tonight" is a different question from "who is staying".
-- NULL, not a default: plates recorded before this column existed have no
-- honest answer, and guessing one would put a number in the parking count
-- that nobody ever typed.
IF OBJECT_ID('dbo.booking_vehicles', 'U') IS NOT NULL AND COL_LENGTH('dbo.booking_vehicles', 'vehicle_type') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.booking_vehicles ADD vehicle_type NVARCHAR(20) NULL');
    EXEC('ALTER TABLE dbo.booking_vehicles ADD CONSTRAINT ck_booking_vehicles_type
          CHECK (vehicle_type IS NULL OR vehicle_type IN (''TWO_WHEELER'', ''FOUR_WHEELER'', ''TRAVELLER'', ''BUS''))');
END

-- The primary guest (name/phone/ID proof) stays on dbo.bookings — this
-- table holds every *additional* occupant, each with their own optional
-- phone and ID proof, up to the booking's num_guests.
IF OBJECT_ID('dbo.booking_guests', 'U') IS NULL
CREATE TABLE dbo.booking_guests (
    id                 BIGINT IDENTITY(1,1) PRIMARY KEY,
    booking_id         BIGINT NOT NULL REFERENCES dbo.bookings(id),
    guest_name         NVARCHAR(200) NOT NULL,
    guest_phone        NVARCHAR(20) NULL,
    id_proof_type      NVARCHAR(30) NULL,
    id_proof_document  NVARCHAR(255) NULL,
    is_child           BIT NOT NULL DEFAULT 0,
    created_at         DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_booking_guests_booking' AND object_id = OBJECT_ID('dbo.booking_guests'))
CREATE INDEX ix_booking_guests_booking ON dbo.booking_guests(booking_id);

-- is_child — booking now asks for adults and children separately, so a room
-- of six can be read as "4 adults and 2 children" instead of a bare count.
-- The primary guest on dbo.bookings is always an adult, and adults are
-- derived as num_guests minus the children on file rather than counted from
-- this table, so bookings made before this column existed (and guests added
-- at check-in) still add up.
IF OBJECT_ID('dbo.booking_guests', 'U') IS NOT NULL AND COL_LENGTH('dbo.booking_guests', 'is_child') IS NULL
    ALTER TABLE dbo.booking_guests ADD is_child BIT NOT NULL CONSTRAINT df_booking_guests_is_child DEFAULT 0;

-- Snapshot of the per-night price breakdown computed at booking time
-- (same [{date, total}] shape as pricing.service.js's priceStay()). Billing
-- reads this to tax each night on its actual rate instead of an average —
-- and, per the "snapshot, never recompute" rule, never re-runs the pricing
-- engine at bill time, so a later season/feature edit can't move an issued
-- bill. NULL on bookings created before this column existed; billing falls
-- back to an even split of total_price across nights for those.
IF OBJECT_ID('dbo.bookings', 'U') IS NOT NULL AND COL_LENGTH('dbo.bookings', 'nightly_breakdown') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.bookings ADD nightly_breakdown NVARCHAR(MAX) NULL');
    EXEC('ALTER TABLE dbo.bookings ADD CONSTRAINT ck_bookings_nightly_breakdown_json CHECK (nightly_breakdown IS NULL OR ISJSON(nightly_breakdown) = 1)');
END

-- base_price_override — the rate reception actually agreed for this stay,
-- standing in for the room category's base_price when the booking is priced.
-- Seasons and switchable charges still apply on top of it, exactly as they do
-- to the category price, so an override moves the floor and nothing else.
-- NULL (the normal case) means "charge the category's price".
IF OBJECT_ID('dbo.bookings', 'U') IS NOT NULL AND COL_LENGTH('dbo.bookings', 'base_price_override') IS NULL
    ALTER TABLE dbo.bookings ADD base_price_override DECIMAL(10,2) NULL;

-- id_proof_document — the guest's ID proof is uploaded (image or PDF) and
-- stored on disk under uploads/id-proofs, referenced here by filename.
IF OBJECT_ID('dbo.bookings', 'U') IS NOT NULL AND COL_LENGTH('dbo.bookings', 'id_proof_document') IS NULL
    ALTER TABLE dbo.bookings ADD id_proof_document NVARCHAR(255) NULL;

-- id_proof_number — was retired in favour of the upload, and is back as an
-- *alternative* to it rather than a replacement for it. A desk that can read a
-- number off a card but has no scanner to hand can still register the guest,
-- which is what the upload-only rule made impossible. Either satisfies the
-- "this guest identified themselves" requirement; neither is required when the
-- other is present. See the guards in bookings.controller.js.
--
-- Deliberately not validated per ID type: an Aadhaar is 12 digits and a
-- passport is not, and a desk mistyping one is a correction, not a security
-- boundary — the document upload is what carries evidential weight.
IF OBJECT_ID('dbo.bookings', 'U') IS NOT NULL AND COL_LENGTH('dbo.bookings', 'id_proof_number') IS NULL
    ALTER TABLE dbo.bookings ADD id_proof_number NVARCHAR(50) NULL;

IF OBJECT_ID('dbo.booking_guests', 'U') IS NOT NULL AND COL_LENGTH('dbo.booking_guests', 'id_proof_number') IS NULL
    ALTER TABLE dbo.booking_guests ADD id_proof_number NVARCHAR(50) NULL;

-- An additional guest's postal address (optional), as on dbo.bookings.guest_address.
IF OBJECT_ID('dbo.booking_guests', 'U') IS NOT NULL AND COL_LENGTH('dbo.booking_guests', 'address') IS NULL
    ALTER TABLE dbo.booking_guests ADD address NVARCHAR(500) NULL;

-- The returning-guest suggestions offered while a name is being typed into the
-- booking form, which run a debounced query per keystroke against one lodge's
-- history. The search matches anywhere in the name, so this can't seek on the
-- name itself — what it does is keep the scan inside one lodge and carry every
-- column the suggestion list reads, so the query never touches the table.
--
-- Placed here, below the ALTERs, rather than beside the other bookings index:
-- this file runs as one batch, and on a database that predates
-- id_proof_document that column does not exist until the statement above has
-- run. EXEC on top of that, so the INCLUDE list isn't parsed before then
-- either — the same deferral as ix_food_orders_public_token near the end.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_bookings_lodge_guest_name' AND object_id = OBJECT_ID('dbo.bookings'))
    EXEC('CREATE INDEX ix_bookings_lodge_guest_name ON dbo.bookings(lodge_id, guest_name)
          INCLUDE (guest_phone, id_proof_type, id_proof_document, check_in_date, status)');

-- GST slabs for accommodation (SAC 996311) — a rate change is a row update,
-- not a deploy. Looked up by nightly rate: the first row (ascending by
-- max_amount, NULL last) whose max_amount the rate falls at-or-under.
IF OBJECT_ID('dbo.gst_slabs', 'U') IS NULL
BEGIN
    CREATE TABLE dbo.gst_slabs (
        id            BIGINT IDENTITY(1,1) PRIMARY KEY,
        max_amount    DECIMAL(10,2) NULL,
        rate_percent  DECIMAL(5,2) NOT NULL,
        is_active     BIT NOT NULL DEFAULT 1,
        created_at    DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
    );
    INSERT INTO dbo.gst_slabs (max_amount, rate_percent) VALUES
        (1000,  0),
        (7500,  5),
        (NULL, 18);
END

-- One running invoice number sequence per lodge per side. Bills of supply
-- share the GST-side series (both are "GST side" documents). Allocated with
-- an atomic UPDATE ... OUTPUT in billing.service.js — never SELECT MAX()+1.
IF OBJECT_ID('dbo.invoice_series', 'U') IS NULL
CREATE TABLE dbo.invoice_series (
    id            BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id      BIGINT NOT NULL REFERENCES dbo.lodges(id),
    series_type   NVARCHAR(10) NOT NULL
        CONSTRAINT ck_invoice_series_type CHECK (series_type IN ('GST', 'NON_GST')),
    prefix        NVARCHAR(20) NOT NULL,
    next_number   INT NOT NULL DEFAULT 1,
    CONSTRAINT uq_invoice_series_lodge_type UNIQUE (lodge_id, series_type)
);

-- The issued bill for a booking (flow 08/09: assemble folio, choose
-- document type, collect balance). One ISSUED invoice per booking at a
-- time — the filtered unique index allows a VOID followed by a fresh
-- reissue, matching "issued invoices are immutable, void in place, reissue".
IF OBJECT_ID('dbo.invoices', 'U') IS NULL
CREATE TABLE dbo.invoices (
    id                    BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id              BIGINT NOT NULL REFERENCES dbo.lodges(id),
    -- NULL, not NOT NULL: a food bill (see food_orders below) has no booking
    -- behind it at all, and issueFoodInvoice inserts this column NULL for one.
    -- uq_invoices_booking_active is built to expect that (see its own comment,
    -- just below), so it and this column have to agree.
    booking_id            BIGINT NULL REFERENCES dbo.bookings(id),
    document_type         NVARCHAR(20) NOT NULL
        CONSTRAINT ck_invoices_document_type CHECK (document_type IN ('TAX_INVOICE', 'BILL_OF_SUPPLY', 'CASH_RECEIPT')),
    billing_side          NVARCHAR(10) NOT NULL
        CONSTRAINT ck_invoices_billing_side CHECK (billing_side IN ('GST', 'NON_GST')),
    invoice_number        NVARCHAR(50) NOT NULL,
    room_subtotal         DECIMAL(10,2) NOT NULL,
    cgst_amount           DECIMAL(10,2) NOT NULL DEFAULT 0,
    sgst_amount           DECIMAL(10,2) NOT NULL DEFAULT 0,
    round_off             DECIMAL(10,2) NOT NULL DEFAULT 0,
    total_amount          DECIMAL(10,2) NOT NULL,
    advance_paid          DECIMAL(10,2) NOT NULL DEFAULT 0,
    balance_collected     DECIMAL(10,2) NOT NULL DEFAULT 0,
    balance_payment_method NVARCHAR(20) NULL
        CONSTRAINT ck_invoices_payment_method CHECK (balance_payment_method IN ('CASH', 'UPI', 'CARD')),
    status                NVARCHAR(10) NOT NULL DEFAULT 'ISSUED'
        CONSTRAINT ck_invoices_status CHECK (status IN ('ISSUED', 'VOID')),
    void_reason           NVARCHAR(200) NULL,
    voided_at             DATETIMEOFFSET NULL,
    created_by            BIGINT NULL REFERENCES dbo.users(id),
    created_at            DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    -- Who a food-only bill was cut for, on a tab with no booking or function to
    -- read a name off (migration 059). Set only when the tab being closed is a
    -- counter takeaway — a table or room tab is more than one payer, or belongs
    -- to whoever is already checked into that room, so neither has one name to
    -- store here. Copied at issue time from food_orders.guest_name/guest_phone,
    -- which a counter order already requires at placement.
    customer_name         NVARCHAR(200) NULL,
    customer_phone        NVARCHAR(20) NULL
);

-- One active invoice per booking. The `booking_id IS NOT NULL` half is not
-- redundant: a food bill has no booking, and SQL Server treats every NULL in a
-- unique index as the *same* value — so without it the index allowed exactly
-- one food bill per property, ever, and the second one failed with a
-- duplicate-key error on a null booking_id.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_invoices_booking_active' AND object_id = OBJECT_ID('dbo.invoices'))
CREATE UNIQUE INDEX uq_invoices_booking_active ON dbo.invoices(booking_id)
    WHERE status = 'ISSUED' AND booking_id IS NOT NULL;

-- The receipt handed to a guest who pays an advance when the booking is taken.
-- Under GST an advance against a supply is a Receipt Voucher (Rule 50) — not an
-- invoice: it acknowledges money received against a stay that has not happened
-- yet, and the tax invoice cut at checkout is a separate document reporting the
-- whole stay.
--
-- Its own table rather than a row in dbo.invoices, because the filtered unique
-- index there allows one ISSUED invoice per booking and an advance receipt is
-- not that invoice — a booking can have both, and (part payments) more than one
-- receipt.
--
-- Amounts are GST-inclusive, like every price in this system: amount_received is
-- what the guest actually handed over, and cgst/sgst are the tax already inside
-- it, extracted by billing.service.js's taxWithin. That is what keeps the final
-- bill's arithmetic untouched — it subtracts the same inclusive advance from an
-- inclusive total, so nobody is taxed twice.
IF OBJECT_ID('dbo.advance_receipts', 'U') IS NULL
CREATE TABLE dbo.advance_receipts (
    id                  BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id            BIGINT NOT NULL REFERENCES dbo.lodges(id),
    booking_id          BIGINT NOT NULL REFERENCES dbo.bookings(id),
    receipt_number      NVARCHAR(50) NOT NULL,
    -- RECEIPT_VOUCHER where the lodge is GST registered and the stay is
    -- taxable, ADVANCE_RECEIPT where there is no tax to state. The document
    -- prints its own title from this.
    document_type       NVARCHAR(20) NOT NULL
        CONSTRAINT ck_advance_receipts_document_type
        CHECK (document_type IN ('RECEIPT_VOUCHER', 'ADVANCE_RECEIPT')),
    billing_side        NVARCHAR(10) NOT NULL
        CONSTRAINT ck_advance_receipts_billing_side CHECK (billing_side IN ('GST', 'NON_GST')),
    -- What the guest handed over, tax inside.
    amount_received     DECIMAL(10,2) NOT NULL,
    -- The tax sitting inside amount_received, and the rate it was taken at.
    -- Snapshotted rather than re-derived: a later rate change must not move a
    -- figure on a document already in a guest's hand.
    cgst_amount         DECIMAL(10,2) NOT NULL CONSTRAINT df_advance_receipts_cgst DEFAULT 0,
    sgst_amount         DECIMAL(10,2) NOT NULL CONSTRAINT df_advance_receipts_sgst DEFAULT 0,
    rate_percent        DECIMAL(5,2) NOT NULL CONSTRAINT df_advance_receipts_rate DEFAULT 0,
    -- The stay total when this was issued. A live receipt prints the booking's
    -- current total instead (mapReceipt); a void or cancelled one prints this.
    stay_total          DECIMAL(10,2) NOT NULL,
    -- The adjustment that took stay_total to the whole rupee the final bill
    -- will ask for. Frozen with it, so a reprint states what was issued.
    round_off           DECIMAL(10,2) NOT NULL CONSTRAINT df_advance_receipts_round_off DEFAULT 0,
    payment_method      NVARCHAR(20) NOT NULL
        CONSTRAINT ck_advance_receipts_payment_method
        CHECK (payment_method IN ('CASH', 'UPI', 'CARD')),
    payment_reference   NVARCHAR(64) NULL,
    status              NVARCHAR(10) NOT NULL CONSTRAINT df_advance_receipts_status DEFAULT 'ISSUED'
        CONSTRAINT ck_advance_receipts_status CHECK (status IN ('ISSUED', 'VOID')),
    void_reason         NVARCHAR(200) NULL,
    voided_at           DATETIMEOFFSET NULL,
    created_by          BIGINT NULL REFERENCES dbo.users(id),
    created_at          DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

-- A receipt number is a money document's identity: unique per lodge even across
-- a void, so a voided receipt's number is never reissued.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_advance_receipts_number' AND object_id = OBJECT_ID('dbo.advance_receipts'))
CREATE UNIQUE INDEX uq_advance_receipts_number ON dbo.advance_receipts(lodge_id, receipt_number);

-- "What has this booking been given?" — asked by the booking detail screen on
-- every open, and by the issue path to stop a second receipt for the same money.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_advance_receipts_booking' AND object_id = OBJECT_ID('dbo.advance_receipts'))
CREATE INDEX ix_advance_receipts_booking ON dbo.advance_receipts(booking_id, status);

-- How a settlement was actually tendered, one row per method.
--
-- A guest often hands over money in two ways — some cash, the rest by UPI or
-- card. Both money documents record exactly one method
-- (invoices.balance_payment_method, advance_receipts.payment_method), so the
-- desk had to pick one and the other half was filed under a method it never
-- used. That misstates the takings by mode and prints something untrue on the
-- guest's own bill.
--
-- One table serves both documents: a payment is the same fact whichever
-- document acknowledges it, and a second table would be a second set of
-- constraints to keep in step.
--
-- IMPORTANT: these lines only ever *split* a total, never carry one.
-- bookings.advance_amount is written by five different paths — booking create,
-- check-in, an edit that can set any value or clear it, receipt issue, and a
-- void that floors it to NULL — so a report summing these lines instead of
-- reading that column would invent or lose money the first time a booking was
-- corrected. getCollectionsInPeriod reads totals as it always has and uses
-- these lines only to apportion them.
--
-- Nothing historical is backfilled. A document with no lines reads as a single
-- line built from its own scalar columns, which is what every bill and receipt
-- issued before this table existed actually is.
IF OBJECT_ID('dbo.payment_lines', 'U') IS NULL
CREATE TABLE dbo.payment_lines (
    id                  BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id            BIGINT NOT NULL REFERENCES dbo.lodges(id),
    -- Exactly one parent, enforced below. No booking_id: reachable through
    -- either parent, and a denormalised copy is a third thing to keep in step
    -- when a receipt is voided.
    invoice_id          BIGINT NULL REFERENCES dbo.invoices(id),
    advance_receipt_id  BIGINT NULL REFERENCES dbo.advance_receipts(id),
    method              NVARCHAR(20) NOT NULL
        CONSTRAINT ck_payment_lines_method CHECK (method IN ('CASH', 'UPI', 'CARD')),
    -- Strictly positive. A zero line is not a payment; a negative one is a
    -- refund, which is a void against the document rather than a line on it.
    amount              DECIMAL(10,2) NOT NULL
        CONSTRAINT ck_payment_lines_amount CHECK (amount > 0),
    -- Same rule as everywhere money changes hands here: UPI and card leave a
    -- number on both sides and it is recorded, cash leaves none.
    reference           NVARCHAR(64) NULL,
    -- Insertion order is entry order is print order, so there is no sort
    -- column. Deliberately NOT a payment date: the collections report dates
    -- money by booking/invoice creation, and a real payment date here would
    -- invite changing that proxy — which moves figures in periods already
    -- reconciled. That is its own decision.
    created_at          DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    -- A line belongs to a bill or to an advance receipt, never both and never
    -- neither. Written as a sum rather than an OR pair so "exactly one" is
    -- stated once instead of as two clauses that can drift apart.
    -- Third parent (migration 158): a room paid for at its own checkout while
    -- the rest of the booking stays. Re-parented onto the final invoice.
    room_settlement_id  BIGINT NULL,
    CONSTRAINT ck_payment_lines_parent CHECK (
        (CASE WHEN invoice_id IS NULL THEN 0 ELSE 1 END)
      + (CASE WHEN advance_receipt_id IS NULL THEN 0 ELSE 1 END)
      + (CASE WHEN room_settlement_id IS NULL THEN 0 ELSE 1 END) = 1)
);

-- Both reads are "the lines of this one document", one index per parent.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_payment_lines_invoice' AND object_id = OBJECT_ID('dbo.payment_lines'))
CREATE INDEX ix_payment_lines_invoice ON dbo.payment_lines(invoice_id) WHERE invoice_id IS NOT NULL;

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_payment_lines_receipt' AND object_id = OBJECT_ID('dbo.payment_lines'))
CREATE INDEX ix_payment_lines_receipt ON dbo.payment_lines(advance_receipt_id) WHERE advance_receipt_id IS NOT NULL;

-- Every copy of a bill handed to a guest over WhatsApp, and the token that copy
-- is reachable by. (migration 058)
--
-- A bill sent on WhatsApp travels as a link, not as an attachment: the
-- provider's SendMessage takes an approved template and its text variables and
-- has no way to carry a file. So the PDF is stored and one of the template's
-- variables is the URL it is stored at.
--
-- That URL is opened by the guest, who has no login — the row is what stands in
-- for one. `token` is the whole of the credential, so it is generated with
-- crypto.randomUUID and is the only way in: no id is guessable into a
-- neighbouring bill, because the id is never in the URL.
--
-- The file lives on disk under uploads/bill-shares (see billShareUpload.js) and
-- `filename` names it there. The row is the index; the disk holds the bytes.
--
-- One row per send rather than one per invoice. A bill re-sent because the
-- first number was wrong is a second delivery to a second phone, and a desk
-- asking "did this reach the guest" needs both attempts, not the last one.
IF OBJECT_ID('dbo.bill_shares', 'U') IS NULL
CREATE TABLE dbo.bill_shares (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    invoice_id     BIGINT NOT NULL REFERENCES dbo.invoices(id),
    -- The credential the guest's link carries. Unique because it is looked up
    -- on its own — a duplicate would serve one guest another's bill.
    token          NVARCHAR(64) NOT NULL,
    -- Where the bytes are on disk, relative to the bill-shares directory.
    filename       NVARCHAR(120) NOT NULL,
    -- What was actually dialled, normalised to the provider's shape, so a
    -- misdelivery can be traced to the number rather than to the guest the
    -- bill was for.
    phone          NVARCHAR(20) NULL,
    channel        NVARCHAR(20) NOT NULL
        CONSTRAINT ck_bill_shares_channel CHECK (channel IN ('WHATSAPP', 'EMAIL')),
    -- 'SENT' or 'FAILED'. The provider accepting the message is all this can
    -- honestly record: delivery to the handset is not reported back.
    status         NVARCHAR(20) NOT NULL
        CONSTRAINT ck_bill_shares_status CHECK (status IN ('SENT', 'FAILED')),
    -- The provider's own description when it said no, which is what separates
    -- "number not on WhatsApp" from "template not approved".
    error          NVARCHAR(400) NULL,
    -- The provider's campaign id for a send that went through, so a disputed
    -- delivery can be taken back to them with a reference.
    campaign_id    NVARCHAR(100) NULL,
    sent_by        BIGINT NULL REFERENCES dbo.users(id),
    created_at     DATETIME2(0) NOT NULL CONSTRAINT df_bill_shares_created DEFAULT SYSUTCDATETIME()
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_bill_shares_token' AND object_id = OBJECT_ID('dbo.bill_shares'))
CREATE UNIQUE INDEX uq_bill_shares_token ON dbo.bill_shares(token);

-- The detail screen lists what has been sent for one bill, newest first.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_bill_shares_invoice' AND object_id = OBJECT_ID('dbo.bill_shares'))
CREATE INDEX ix_bill_shares_invoice ON dbo.bill_shares(invoice_id, id DESC);

-- The advance receipt's equivalent of bill_shares (see migration 062). A
-- separate table rather than a nullable second FK on bill_shares: a receipt
-- is not an invoice, and the two must never be confused at the database's
-- own constraint level.
IF OBJECT_ID('dbo.receipt_shares', 'U') IS NULL
CREATE TABLE dbo.receipt_shares (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    receipt_id     BIGINT NOT NULL REFERENCES dbo.advance_receipts(id),
    token          NVARCHAR(64) NOT NULL,
    filename       NVARCHAR(120) NOT NULL,
    phone          NVARCHAR(20) NULL,
    channel        NVARCHAR(20) NOT NULL
        CONSTRAINT ck_receipt_shares_channel CHECK (channel IN ('WHATSAPP', 'EMAIL')),
    status         NVARCHAR(20) NOT NULL
        CONSTRAINT ck_receipt_shares_status CHECK (status IN ('SENT', 'FAILED')),
    error          NVARCHAR(400) NULL,
    campaign_id    NVARCHAR(100) NULL,
    sent_by        BIGINT NULL REFERENCES dbo.users(id),
    created_at     DATETIME2(0) NOT NULL CONSTRAINT df_receipt_shares_created DEFAULT SYSUTCDATETIME()
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_receipt_shares_token' AND object_id = OBJECT_ID('dbo.receipt_shares'))
CREATE UNIQUE INDEX uq_receipt_shares_token ON dbo.receipt_shares(token);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_receipt_shares_receipt' AND object_id = OBJECT_ID('dbo.receipt_shares'))
CREATE INDEX ix_receipt_shares_receipt ON dbo.receipt_shares(receipt_id, id DESC);

-- The guest side of "how was your stay" (or, since 141, "how was your event")
-- — a page this app hosts itself (see migration 137), not a link the owner
-- has to go find and paste in. One row is both the WhatsApp message's
-- credential (token) and the answer to "has this already been asked" — the
-- sweep behind it only considers a booking or function with no row here
-- yet, and inserts before attempting the send, so a retry can never
-- double-ask. rating/comment/submitted_at stay NULL until the guest or
-- organiser actually fills the page in.
IF OBJECT_ID('dbo.feedback_requests', 'U') IS NULL
CREATE TABLE dbo.feedback_requests (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    booking_id     BIGINT NOT NULL REFERENCES dbo.bookings(id),
    token          NVARCHAR(32) NOT NULL,
    requested_at   DATETIMEOFFSET NOT NULL CONSTRAINT df_feedback_requests_requested DEFAULT SYSDATETIMEOFFSET(),
    rating         TINYINT NULL CONSTRAINT ck_feedback_requests_rating CHECK (rating BETWEEN 1 AND 5),
    comment        NVARCHAR(1000) NULL,
    submitted_at   DATETIMEOFFSET NULL,
    CONSTRAINT uq_feedback_requests_booking UNIQUE (booking_id)
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_feedback_requests_token' AND object_id = OBJECT_ID('dbo.feedback_requests'))
CREATE UNIQUE INDEX uq_feedback_requests_token ON dbo.feedback_requests(token);

-- A request against a stay or a function, never both and never neither (141)
-- — same "stay or function" split dbo.advance_receipts and dbo.invoices
-- already took. A plain UNIQUE constraint allows only one NULL in SQL
-- Server, so once booking_id started going NULL for every event's row, that
-- dedup had to move to a pair of filtered unique indexes instead.
IF EXISTS (
    SELECT 1 FROM sys.columns
    WHERE object_id = OBJECT_ID('dbo.feedback_requests') AND name = 'booking_id' AND is_nullable = 0
)
BEGIN
    IF EXISTS (SELECT 1 FROM sys.key_constraints WHERE name = 'uq_feedback_requests_booking' AND parent_object_id = OBJECT_ID('dbo.feedback_requests'))
        ALTER TABLE dbo.feedback_requests DROP CONSTRAINT uq_feedback_requests_booking;

    ALTER TABLE dbo.feedback_requests ALTER COLUMN booking_id BIGINT NULL;

    CREATE UNIQUE INDEX uq_feedback_requests_booking_active ON dbo.feedback_requests(booking_id)
        WHERE booking_id IS NOT NULL;
END;

IF COL_LENGTH('dbo.feedback_requests', 'event_booking_id') IS NULL
    EXEC('ALTER TABLE dbo.feedback_requests ADD event_booking_id BIGINT NULL REFERENCES dbo.event_bookings(id)');

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_feedback_requests_parent')
    EXEC('ALTER TABLE dbo.feedback_requests ADD CONSTRAINT ck_feedback_requests_parent CHECK (
        (CASE WHEN booking_id IS NULL THEN 0 ELSE 1 END)
      + (CASE WHEN event_booking_id IS NULL THEN 0 ELSE 1 END) = 1)');

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_feedback_requests_event_active' AND object_id = OBJECT_ID('dbo.feedback_requests'))
    EXEC('CREATE UNIQUE INDEX uq_feedback_requests_event_active ON dbo.feedback_requests(event_booking_id)
          WHERE event_booking_id IS NOT NULL');

-- Roles and their permission sets. A row with lodge_id IS NULL is a built-in
-- default shared by every lodge; a row with lodge_id set belongs to that lodge
-- and, when its role_key matches a built-in, overrides it. That's what lets an
-- owner grant extra access to "Reception" without affecting other lodges, and
-- lets them define entirely new roles alongside the built-ins.
IF OBJECT_ID('dbo.roles', 'U') IS NULL
CREATE TABLE dbo.roles (
    id          BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id    BIGINT NULL REFERENCES dbo.lodges(id),
    -- Database default collation on purpose: this is compared column-to-column
    -- against users.role, and a mismatched collation makes that join fail.
    role_key    NVARCHAR(40) NOT NULL,
    name        NVARCHAR(60) NOT NULL,
    description NVARCHAR(200) NULL,
    -- Marks a row that shadows a built-in key. Built-ins can be re-scoped but
    -- never deleted or renamed, so the app always has a role to fall back to.
    is_system   BIT NOT NULL DEFAULT 0,
    permissions NVARCHAR(MAX) NOT NULL DEFAULT '[]',
    is_active   BIT NOT NULL DEFAULT 1,
    created_at  DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_roles_lodge_key UNIQUE (lodge_id, role_key)
);

-- Built-in defaults. OWNER deliberately holds every permission including
-- staff.manage — without it a lodge could lock itself out of this screen.
IF NOT EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'OWNER')
INSERT INTO dbo.roles (lodge_id, role_key, name, description, is_system, permissions) VALUES
    (NULL, 'OWNER', 'Owner', 'Full access to the property, its rates, billing and staff.', 1,
     '["rooms.manage","bookings.manage","billing.manage","guests.view","reports.view","staff.manage"]');

IF NOT EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'RECEPTION')
INSERT INTO dbo.roles (lodge_id, role_key, name, description, is_system, permissions) VALUES
    (NULL, 'RECEPTION', 'Reception', 'Front desk — bookings, check-in/out, billing and the guest register.', 1,
     '["bookings.manage","billing.manage","guests.view"]');

IF NOT EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'KITCHEN')
INSERT INTO dbo.roles (lodge_id, role_key, name, description, is_system, permissions) VALUES
    (NULL, 'KITCHEN', 'Kitchen', 'Food orders only.', 1, '[]');

-- users.role now carries a role_key that may name a lodge-defined role, so the
-- fixed four-value CHECK has to go. The lodge-scope rule below still holds the
-- important invariant (only SUPERADMIN is lodge-less), and every non-superadmin
-- role_key is validated against dbo.roles by the application.
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_users_role')
ALTER TABLE dbo.users DROP CONSTRAINT ck_users_role;

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_users_lodge' AND object_id = OBJECT_ID('dbo.users'))
CREATE INDEX ix_users_lodge ON dbo.users(lodge_id) WHERE lodge_id IS NOT NULL;

-- roles.role_key originally shipped as COLLATE Latin1_General_BIN2 (copied from
-- lodges.slug, where case-sensitivity matters because it's a URL). users.role
-- uses the database default, so joining the two raised
-- "Cannot resolve the collation conflict". Re-align it with the database
-- default; the UNIQUE constraint has to come off and go back on around it.
IF EXISTS (
    SELECT 1 FROM sys.columns
    WHERE object_id = OBJECT_ID('dbo.roles') AND name = 'role_key'
      AND collation_name <> CONVERT(sysname, DATABASEPROPERTYEX(DB_NAME(), 'Collation'))
)
BEGIN
    IF EXISTS (SELECT 1 FROM sys.key_constraints WHERE name = 'uq_roles_lodge_key')
        ALTER TABLE dbo.roles DROP CONSTRAINT uq_roles_lodge_key;
    ALTER TABLE dbo.roles ALTER COLUMN role_key NVARCHAR(40) NOT NULL;
    ALTER TABLE dbo.roles ADD CONSTRAINT uq_roles_lodge_key UNIQUE (lodge_id, role_key);
END

-- ---------------------------------------------------------------------------
-- Food ordering
-- ---------------------------------------------------------------------------

-- What this property actually is. The product started as a rooms-only PMS, so
-- has_rooms defaults to 1 and every existing lodge keeps working untouched.
-- These are four independent bits rather than one property_type enum because
-- the combinations are real: a restaurant with no rooms (0,1,0,1), a lodge
-- that doesn't serve food (1,0,0,0), a lodge serving meals to rooms only
-- (1,1,1,0), and one doing both room and table service (1,1,1,1). An enum
-- would need a new value for each pairing.
IF COL_LENGTH('dbo.lodges', 'has_rooms') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD has_rooms BIT NOT NULL CONSTRAINT df_lodges_has_rooms DEFAULT 1');

IF COL_LENGTH('dbo.lodges', 'serves_food') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD serves_food BIT NOT NULL CONSTRAINT df_lodges_serves_food DEFAULT 0');

-- Room service means the in-room QR flow; table service means the dining-table
-- QR flow. Both hang off serves_food — neither is reachable without it.
IF COL_LENGTH('dbo.lodges', 'food_room_service') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD food_room_service BIT NOT NULL CONSTRAINT df_lodges_food_room_service DEFAULT 0');

IF COL_LENGTH('dbo.lodges', 'food_table_service') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD food_table_service BIT NOT NULL CONSTRAINT df_lodges_food_table_service DEFAULT 0');

-- Every lodge that lets rooms gets an Extra bed extra, because every one of
-- them has an extra bed to sell. The rate is seeded at 0 for the owner to set
-- on Rooms & rates: a made-up price here would be billed to real guests at a
-- number nobody chose. A lodge that already has a row by that name keeps its
-- own rate and simply gains the counter. Sits here rather than beside the
-- table because it reads has_rooms, added just above.
--
-- EXEC, not bare SQL: the batch is compiled in one pass, so a statement naming
-- is_counter directly would fail against a table that doesn't have it yet.
EXEC('UPDATE dbo.switchable_charges SET is_counter = 1
      WHERE name = ''Extra bed'' AND is_counter = 0');

EXEC('INSERT INTO dbo.switchable_charges (lodge_id, name, charge_per_night, is_counter)
      SELECT l.id, ''Extra bed'', 0, 1
      FROM dbo.lodges l
      WHERE l.has_rooms = 1
        AND NOT EXISTS (
          SELECT 1 FROM dbo.switchable_charges sc
          WHERE sc.lodge_id = l.id AND sc.name = ''Extra bed''
        )');

-- The PIN a guest types to order from their room's QR. Issued at check-in and
-- cleared at check-out, so a QR stuck to the wall is only live while somebody
-- is actually staying in that room — the QR itself carries no secret.
IF COL_LENGTH('dbo.bookings', 'food_pin') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD food_pin NVARCHAR(6) NULL');

IF OBJECT_ID('dbo.menu_categories', 'U') IS NULL
CREATE TABLE dbo.menu_categories (
    id          BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id    BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name        NVARCHAR(100) NOT NULL,
    sort_order  INT NOT NULL DEFAULT 0,
    is_active   BIT NOT NULL DEFAULT 1,
    created_at  DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_menu_categories_lodge_name UNIQUE (lodge_id, name)
);

-- is_available is the kitchen's "we're out of this today" toggle and is
-- deliberately separate from is_active, which is the owner retiring an item.
-- Reachable from the kitchen screen per the ordering rules — an item that
-- runs out at 8pm can't wait for the owner to log in.
--
-- No modifiers in v1: half and full plates are two rows, not one row with
-- options. That keeps an order line a flat (item, qty, price) and avoids a
-- price-resolution step between the menu and the kitchen ticket.
IF OBJECT_ID('dbo.menu_items', 'U') IS NULL
CREATE TABLE dbo.menu_items (
    id            BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id      BIGINT NOT NULL REFERENCES dbo.lodges(id),
    category_id   BIGINT NOT NULL REFERENCES dbo.menu_categories(id),
    name          NVARCHAR(150) NOT NULL,
    description   NVARCHAR(300) NULL,
    price         DECIMAL(10,2) NOT NULL
        CONSTRAINT ck_menu_items_price CHECK (price >= 0),
    food_type     NVARCHAR(10) NOT NULL DEFAULT 'VEG'
        CONSTRAINT ck_menu_items_food_type CHECK (food_type IN ('VEG', 'NON_VEG')),
    is_available  BIT NOT NULL DEFAULT 1,
    sort_order    INT NOT NULL DEFAULT 0,
    is_active     BIT NOT NULL DEFAULT 1,
    created_at    DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_menu_items_category_name UNIQUE (category_id, name)
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_menu_items_lodge' AND object_id = OBJECT_ID('dbo.menu_items'))
CREATE INDEX ix_menu_items_lodge ON dbo.menu_items(lodge_id, category_id);

-- image_filename — a photo of the dish, stored on disk under
-- uploads/menu-images and referenced here by filename, exactly as room photos
-- are. A guest ordering from a phone buys with their eyes, and a menu that is
-- a wall of names sells the cheap familiar things and nothing else.
-- NULL is the norm: a kitchen photographs its signature dishes, not all forty.
IF OBJECT_ID('dbo.menu_items', 'U') IS NOT NULL AND COL_LENGTH('dbo.menu_items', 'image_filename') IS NULL
    ALTER TABLE dbo.menu_items ADD image_filename NVARCHAR(255) NULL;

-- Egg was a third food type sitting between veg and non-veg, and it is gone:
-- the mark a guest actually reads is the one that answers "can I eat this",
-- and for everyone the veg mark is for, an omelette is on the far side of the
-- line with the chicken. Two types, and every egg dish keeps its name, price
-- and section — only its mark changes.
--
-- The rows have to move before the constraint that forbids them goes on, and
-- the constraint has to come off before the rows can move, so the drop is
-- first. Guarded on the old definition still mentioning EGG, so this is a
-- no-op on every run after the first; the ADD is guarded on absence instead,
-- which also puts the constraint back if it was ever dropped by hand.
IF OBJECT_ID('dbo.menu_items', 'U') IS NOT NULL
BEGIN
    IF EXISTS (
        SELECT 1 FROM sys.check_constraints
        WHERE name = 'ck_menu_items_food_type'
          AND parent_object_id = OBJECT_ID('dbo.menu_items')
          AND definition LIKE '%EGG%'
    )
        EXEC('ALTER TABLE dbo.menu_items DROP CONSTRAINT ck_menu_items_food_type');

    EXEC('UPDATE dbo.menu_items SET food_type = ''NON_VEG'' WHERE food_type = ''EGG''');

    IF NOT EXISTS (
        SELECT 1 FROM sys.check_constraints
        WHERE name = 'ck_menu_items_food_type'
          AND parent_object_id = OBJECT_ID('dbo.menu_items')
    )
        EXEC('ALTER TABLE dbo.menu_items ADD CONSTRAINT ck_menu_items_food_type CHECK (food_type IN (''VEG'', ''NON_VEG''))');
END

-- A dining table, for properties doing table service. qr_token is what the
-- table's QR encodes: a random opaque string rather than the table label, so
-- the URLs can't be walked by incrementing a number. BIN2 because it's
-- compared as a URL segment and case has to matter.
IF OBJECT_ID('dbo.dining_tables', 'U') IS NULL
CREATE TABLE dbo.dining_tables (
    id          BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id    BIGINT NOT NULL REFERENCES dbo.lodges(id),
    label       NVARCHAR(40) NOT NULL,
    seats       INT NULL
        CONSTRAINT ck_dining_tables_seats CHECK (seats IS NULL OR seats > 0),
    qr_token    NVARCHAR(32) COLLATE Latin1_General_BIN2 NOT NULL UNIQUE,
    is_active   BIT NOT NULL DEFAULT 1,
    created_at  DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_dining_tables_lodge_label UNIQUE (lodge_id, label)
);

-- Order numbers restart at 1 each day and are read aloud across a kitchen
-- ("order 14 is ready"), so they have to be short and per-day, not a global
-- identity. Allocated with an atomic MERGE in orders.service.js — never
-- SELECT MAX()+1, same rule as invoice_series.
IF OBJECT_ID('dbo.food_order_counters', 'U') IS NULL
CREATE TABLE dbo.food_order_counters (
    lodge_id     BIGINT NOT NULL REFERENCES dbo.lodges(id),
    order_date   DATE NOT NULL,
    next_number  INT NOT NULL DEFAULT 1,
    CONSTRAINT pk_food_order_counters PRIMARY KEY (lodge_id, order_date)
);

-- One order, from a room QR, a table QR, or typed in at the counter.
--
-- PENDING exists only for table orders: a table QR has no booking behind it,
-- so anyone who has ever scanned it could place an order from anywhere. Rather
-- than gate that with a login the guest doesn't have, a table order waits for
-- the kitchen to accept it before it becomes a ticket. Room orders clear the
-- booking PIN before they're written at all, so they start at QUEUED and the
-- kitchen sees them immediately.
--
-- booking_id is captured at placement so a later check-out can't orphan the
-- charge — folio posting (next pass) needs to know which stay owes for it.
IF OBJECT_ID('dbo.food_orders', 'U') IS NULL
CREATE TABLE dbo.food_orders (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    order_date     DATE NOT NULL,
    order_number   INT NOT NULL,
    source         NVARCHAR(10) NOT NULL
        CONSTRAINT ck_food_orders_source CHECK (source IN ('ROOM', 'TABLE', 'COUNTER')),
    room_id        BIGINT NULL REFERENCES dbo.rooms(id),
    booking_id     BIGINT NULL REFERENCES dbo.bookings(id),
    table_id       BIGINT NULL REFERENCES dbo.dining_tables(id),
    guest_name     NVARCHAR(200) NULL,
    guest_phone    NVARCHAR(20) NULL,
    note           NVARCHAR(300) NULL,
    status         NVARCHAR(12) NOT NULL DEFAULT 'PENDING'
        CONSTRAINT ck_food_orders_status CHECK (status IN ('PENDING', 'QUEUED', 'PREPARING', 'READY', 'DELIVERED', 'CANCELLED')),
    subtotal       DECIMAL(10,2) NOT NULL DEFAULT 0,
    placed_at      DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    accepted_at    DATETIMEOFFSET NULL,
    ready_at       DATETIMEOFFSET NULL,
    delivered_at   DATETIMEOFFSET NULL,
    cancelled_at   DATETIMEOFFSET NULL,
    cancel_reason  NVARCHAR(200) NULL,
    created_by     BIGINT NULL REFERENCES dbo.users(id),
    CONSTRAINT uq_food_orders_number UNIQUE (lodge_id, order_date, order_number),
    -- A room order without a room, or a table order without a table, is a bug
    -- that would reach the kitchen as an unservable ticket. Caught here.
    CONSTRAINT ck_food_orders_target CHECK (
        (source = 'ROOM'  AND room_id IS NOT NULL AND table_id IS NULL) OR
        (source = 'TABLE' AND table_id IS NOT NULL AND room_id IS NULL) OR
        (source = 'COUNTER' AND room_id IS NULL AND table_id IS NULL)
    )
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_food_orders_queue' AND object_id = OBJECT_ID('dbo.food_orders'))
CREATE INDEX ix_food_orders_queue ON dbo.food_orders(lodge_id, status, placed_at);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_food_orders_date' AND object_id = OBJECT_ID('dbo.food_orders'))
CREATE INDEX ix_food_orders_date ON dbo.food_orders(lodge_id, order_date);

-- Name and price are snapshotted onto the line, not read back through
-- menu_item_id — the same "snapshot, never recompute" rule the nightly
-- breakdown follows. Re-pricing the menu at 6pm must not silently restate
-- what a guest was shown at noon. menu_item_id stays only as a soft link for
-- reporting, and goes NULL if the item is later deleted.
IF OBJECT_ID('dbo.food_order_items', 'U') IS NULL
CREATE TABLE dbo.food_order_items (
    id            BIGINT IDENTITY(1,1) PRIMARY KEY,
    order_id      BIGINT NOT NULL REFERENCES dbo.food_orders(id),
    menu_item_id  BIGINT NULL REFERENCES dbo.menu_items(id),
    item_name     NVARCHAR(150) NOT NULL,
    unit_price    DECIMAL(10,2) NOT NULL,
    quantity      INT NOT NULL
        CONSTRAINT ck_food_order_items_quantity CHECK (quantity > 0),
    line_total    DECIMAL(10,2) NOT NULL
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_food_order_items_order' AND object_id = OBJECT_ID('dbo.food_order_items'))
CREATE INDEX ix_food_order_items_order ON dbo.food_order_items(order_id);

-- food.manage (build the menu, tables and QR codes) and orders.manage (work
-- the live queue) are separate because they're separate jobs: the kitchen
-- needs the queue and the availability toggle, and nothing else. Applied to
-- the built-in rows only where they're still at their shipped defaults, so a
-- lodge that has already customised a built-in keeps its own set.
IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'OWNER'
           AND permissions = '["rooms.manage","bookings.manage","billing.manage","guests.view","reports.view","staff.manage"]')
UPDATE dbo.roles
SET permissions = '["rooms.manage","bookings.manage","billing.manage","guests.view","reports.view","staff.manage","food.manage","orders.manage"]'
WHERE lodge_id IS NULL AND role_key = 'OWNER';

IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'RECEPTION'
           AND permissions = '["bookings.manage","billing.manage","guests.view"]')
UPDATE dbo.roles
SET permissions = '["bookings.manage","billing.manage","guests.view","orders.manage"]'
WHERE lodge_id IS NULL AND role_key = 'RECEPTION';

IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'KITCHEN' AND permissions = '[]')
UPDATE dbo.roles
SET permissions = '["orders.manage"]'
WHERE lodge_id IS NULL AND role_key = 'KITCHEN';

-- users.email shipped as `NVARCHAR(255) NULL UNIQUE`, which does not mean what
-- it looks like on SQL Server: a UNIQUE *constraint* treats NULLs as equal, so
-- it permits exactly one row with no email in the entire table. Email is
-- optional for lodge staff (reception logs in by phone), so the second such
-- account ever created failed with a duplicate-key error.
--
-- The fix is a filtered unique index, the same pattern uq_invoices_booking_active
-- uses: emails stay unique among rows that have one, and any number of rows may
-- have none. The original constraint is auto-named, so it's looked up rather
-- than dropped by name.
--
-- Both email and phone (below) were originally unique across the whole table,
-- which blocked the same person from staffing two different lodges. Staff
-- only need to be unique within their own lodge, so both indexes are scoped
-- to (lodge_id, ...) and skip SUPERADMIN rows (lodge_id IS NULL).
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_users_lodge_email' AND object_id = OBJECT_ID('dbo.users'))
BEGIN
    DECLARE @emailConstraint SYSNAME = (
        SELECT TOP 1 kc.name
        FROM sys.key_constraints kc
        JOIN sys.index_columns ic ON ic.object_id = kc.parent_object_id AND ic.index_id = kc.unique_index_id
        JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
        WHERE kc.parent_object_id = OBJECT_ID('dbo.users') AND kc.type = 'UQ' AND c.name = 'email'
    );
    IF @emailConstraint IS NOT NULL
        EXEC('ALTER TABLE dbo.users DROP CONSTRAINT ' + @emailConstraint);

    IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_users_email' AND object_id = OBJECT_ID('dbo.users'))
        DROP INDEX uq_users_email ON dbo.users;

    EXEC('CREATE UNIQUE INDEX uq_users_lodge_email ON dbo.users(lodge_id, email) WHERE lodge_id IS NOT NULL AND email IS NOT NULL');
END

-- Same story for phone: it shipped as a bare table-level UNIQUE constraint,
-- so one phone number could only ever staff one lodge in the system.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_users_lodge_phone' AND object_id = OBJECT_ID('dbo.users'))
BEGIN
    DECLARE @phoneConstraint SYSNAME = (
        SELECT TOP 1 kc.name
        FROM sys.key_constraints kc
        JOIN sys.index_columns ic ON ic.object_id = kc.parent_object_id AND ic.index_id = kc.unique_index_id
        JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
        WHERE kc.parent_object_id = OBJECT_ID('dbo.users') AND kc.type = 'UQ' AND c.name = 'phone'
    );
    IF @phoneConstraint IS NOT NULL
        EXEC('ALTER TABLE dbo.users DROP CONSTRAINT ' + @phoneConstraint);

    EXEC('CREATE UNIQUE INDEX uq_users_lodge_phone ON dbo.users(lodge_id, phone) WHERE lodge_id IS NOT NULL');
END

-- A staff edit that left the email field blank used to write '' rather than
-- NULL. The filtered index above only excludes NULL, so a second staff member
-- edited the same way collided with the first on email = '' and crashed the
-- save with a raw constraint-violation error. Clears the leftover '' rows back
-- to NULL now that the write path is fixed.
UPDATE dbo.users SET email = NULL WHERE email = '';

-- ---------------------------------------------------------------------------
-- Single-link ordering: PIN brute-force defence
-- ---------------------------------------------------------------------------

-- In-room ordering moved from one QR per room to a single link for the whole
-- property, so the room is no longer proved by where the guest is standing —
-- the PIN is the only thing between a stranger and a charge on someone else's
-- folio. A 4-digit PIN is 10,000 values, which is trivial to sweep without a
-- lockout. With this table it takes ~20 days of sustained attack on one room.
--
-- Keyed on the room number *as typed*, not on rooms.id, and deliberately so: a
-- room number that doesn't exist has to accumulate failures and lock exactly
-- like a real one. Keying on an id would mean fake rooms can't be recorded, so
-- a 429 (real room) would read differently from a 401 (unknown room) and hand
-- an attacker a room-enumeration oracle — the very thing the uniform failure
-- response in public.service.js exists to close.
IF OBJECT_ID('dbo.food_pin_lockouts', 'U') IS NULL
CREATE TABLE dbo.food_pin_lockouts (
    lodge_id         BIGINT NOT NULL REFERENCES dbo.lodges(id),
    room_label       NVARCHAR(20) NOT NULL,
    failed_count     INT NOT NULL DEFAULT 0,
    first_failed_at  DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    last_failed_at   DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    locked_until     DATETIMEOFFSET NULL,
    CONSTRAINT pk_food_pin_lockouts PRIMARY KEY (lodge_id, room_label)
);

-- Durable record of failed staff sign-ins — the same backstop food_pin_lockouts
-- gives the guest PIN door, because the in-memory limiter's counters die with
-- the process and Passenger recycles processes on its own schedule. Keyed on
-- the identifier AS TYPED, not on a user id, so guessing against an address
-- that doesn't exist costs the same as guessing against a real account.
-- Mirrors migration 001.
IF OBJECT_ID('dbo.login_attempts', 'U') IS NULL
CREATE TABLE dbo.login_attempts (
    -- Lowercased by the application before it reaches here, so 'Owner@x.com'
    -- and 'owner@x.com' share one budget rather than two.
    identifier       NVARCHAR(255) NOT NULL,
    -- 'STAFF' or 'ADMIN'. The two doors have different budgets and must not
    -- share a counter — the admin door is the key to every property.
    door             NVARCHAR(10) NOT NULL
        CONSTRAINT ck_login_attempts_door CHECK (door IN ('STAFF', 'ADMIN')),
    failed_count     INT NOT NULL DEFAULT 0,
    first_failed_at  DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    last_failed_at   DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    locked_until     DATETIMEOFFSET NULL,
    CONSTRAINT pk_login_attempts PRIMARY KEY (identifier, door)
);

-- Finds rows worth clearing without scanning the whole table.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_login_attempts_last_failed')
    CREATE INDEX ix_login_attempts_last_failed ON dbo.login_attempts (last_failed_at);

-- One-time codes sent over WhatsApp, currently for confirming a password change.
-- Changing a password can lock the rightful owner out of a property, and a
-- stolen session was previously enough to do it. The code moves that check from
-- "something the browser has" to "something the person has".
--
-- The code is stored as a bcrypt hash, expires, and is burned on use. attempts
-- caps guessing: six digits is only strong while the guesser cannot spend a
-- million tries, and this one is already authenticated. user_id binds the code
-- to the account that asked for it, so it cannot be redeemed against another.
-- See migrations/035_otp_store.sql for the full reasoning.
IF OBJECT_ID('dbo.otp_store', 'U') IS NULL
CREATE TABLE dbo.otp_store (
    id           BIGINT IDENTITY(1,1) PRIMARY KEY,
    user_id      BIGINT NOT NULL REFERENCES dbo.users(id),
    -- Normalised to E.164 digits (919876543210). Kept alongside user_id so the
    -- trail still says where a code went after the user's phone is later edited.
    phone        NVARCHAR(20) NOT NULL,
    otp_hash     NVARCHAR(255) NOT NULL,
    purpose      NVARCHAR(30) NOT NULL
        CONSTRAINT ck_otp_store_purpose CHECK (purpose IN ('password_change', 'forgot_password')),
    attempts     INT NOT NULL DEFAULT 0,
    expires_at   DATETIMEOFFSET NOT NULL,
    used         BIT NOT NULL DEFAULT 0,
    created_at   DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

-- Every read is "the newest live code for this account and purpose".
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_otp_store_user_purpose')
    CREATE INDEX ix_otp_store_user_purpose ON dbo.otp_store (user_id, purpose, created_at DESC);

-- Supports the opportunistic sweep of spent and expired rows.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_otp_store_expires_at')
    CREATE INDEX ix_otp_store_expires_at ON dbo.otp_store (expires_at);

-- How a guest's own phone follows their order to the pass. Replaces looking a
-- status up by (room number, order number), which was itself a "is room 12
-- ordering food right now?" oracle on an unauthenticated endpoint. Random and
-- opaque, so holding one tells you nothing about any other order.
IF COL_LENGTH('dbo.food_orders', 'public_token') IS NULL
    EXEC('ALTER TABLE dbo.food_orders ADD public_token NVARCHAR(32) NULL');

-- EXEC, not a bare CREATE INDEX: schema.sql runs as one batch, so a statement
-- naming public_token directly is parsed before the ALTER above has added it
-- and fails with "Invalid column name". Deferring compilation is the same
-- trick the nightly_breakdown migration uses higher up this file.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_food_orders_public_token' AND object_id = OBJECT_ID('dbo.food_orders'))
    EXEC('CREATE UNIQUE INDEX ix_food_orders_public_token ON dbo.food_orders(public_token) WHERE public_token IS NOT NULL');

-- ---------------------------------------------------------------------------
-- Billing for food
-- ---------------------------------------------------------------------------

-- Tax rates now cover two supplies, not one. Accommodation (SAC 996311) is
-- banded by nightly rate; food (SAC 996331) is a flat rate decided by whether
-- the property is "specified premises" — 18% with ITC if it is, 5% without if
-- it isn't — so a FOOD row is selected by that flag rather than by amount.
--
-- applies_to_specified: 1 = only when the lodge is specified premises,
-- 0 = only when it isn't, NULL = regardless (how every ACCOMMODATION row sits).
IF COL_LENGTH('dbo.gst_slabs', 'supply_type') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.gst_slabs ADD supply_type NVARCHAR(20) NOT NULL CONSTRAINT df_gst_slabs_supply DEFAULT ''ACCOMMODATION''');
    EXEC('ALTER TABLE dbo.gst_slabs ADD CONSTRAINT ck_gst_slabs_supply CHECK (supply_type IN (''ACCOMMODATION'', ''FOOD''))');
END

IF COL_LENGTH('dbo.gst_slabs', 'applies_to_specified') IS NULL
    EXEC('ALTER TABLE dbo.gst_slabs ADD applies_to_specified BIT NULL');

IF COL_LENGTH('dbo.gst_slabs', 'sac_code') IS NULL
    EXEC('ALTER TABLE dbo.gst_slabs ADD sac_code NVARCHAR(10) NULL');

-- Accommodation slabs. These were seeded when gst_slabs was first created, but
-- an empty table silently taxes every bill at 0% rather than failing loudly, so
-- they're re-seeded here if they've gone missing.
-- The IF and the INSERT both sit inside EXEC: this batch adds supply_type a few
-- statements above, and anything naming it outside a deferred sub-batch is
-- parsed before the column exists ("Invalid column name"). Same reason the
-- nightly_breakdown and public_token migrations use EXEC.
EXEC('IF NOT EXISTS (SELECT 1 FROM dbo.gst_slabs WHERE supply_type = ''ACCOMMODATION'')
        INSERT INTO dbo.gst_slabs (supply_type, max_amount, rate_percent, applies_to_specified, sac_code) VALUES
            (''ACCOMMODATION'', 1000, 0, NULL, ''996311''),
            (''ACCOMMODATION'', 7500, 5, NULL, ''996311''),
            (''ACCOMMODATION'', NULL, 18, NULL, ''996311'')');

-- Food rates. max_amount is NULL on both: the rate does not depend on the value
-- of the meal, only on the premises.
EXEC('IF NOT EXISTS (SELECT 1 FROM dbo.gst_slabs WHERE supply_type = ''FOOD'')
        INSERT INTO dbo.gst_slabs (supply_type, max_amount, rate_percent, applies_to_specified, sac_code) VALUES
            (''FOOD'', NULL, 5, 0, ''996331''),
            (''FOOD'', NULL, 18, 1, ''996331'')');

-- A restaurant bill has no stay behind it, so booking_id has to be optional.
--
-- Making it nullable is not on its own enough to let several food bills
-- coexist: a unique index treats every NULL as the SAME value, so the filtered
-- index above has to exclude null booking_ids explicitly — which it does, and
-- which is why it has to be dropped and put back around this ALTER. A filtered
-- index that mentions a column blocks any change to that column.
IF EXISTS (
    SELECT 1 FROM sys.columns
    WHERE object_id = OBJECT_ID('dbo.invoices') AND name = 'booking_id' AND is_nullable = 0
)
BEGIN
    IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_invoices_booking_active' AND object_id = OBJECT_ID('dbo.invoices'))
        DROP INDEX uq_invoices_booking_active ON dbo.invoices;

    ALTER TABLE dbo.invoices ALTER COLUMN booking_id BIGINT NULL;

    CREATE UNIQUE INDEX uq_invoices_booking_active ON dbo.invoices(booking_id)
        WHERE status = 'ISSUED' AND booking_id IS NOT NULL;
END

-- Food is a separate supply on its own SAC and its own rate, so it cannot be
-- folded into room_subtotal — GSTR-1 needs the two reported apart. A bill can
-- carry either or both: a stay with room service has both, a closed table has
-- only the food side.
IF COL_LENGTH('dbo.invoices', 'food_subtotal') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.invoices ADD food_subtotal DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_food_subtotal DEFAULT 0');
    EXEC('ALTER TABLE dbo.invoices ADD food_cgst_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_food_cgst DEFAULT 0');
    EXEC('ALTER TABLE dbo.invoices ADD food_sgst_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_food_sgst DEFAULT 0');
END

-- What a food-only bill was raised against, for the header of a restaurant
-- document ("Table 4") and so the same table can be closed again later.
IF COL_LENGTH('dbo.invoices', 'table_id') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD table_id BIGINT NULL REFERENCES dbo.dining_tables(id)');

-- The room half of the same question. Room service ordered against a live stay
-- rides on that stay's bill and has a booking_id, but room service with nobody
-- checked in has no stay to ride on and is billed as its own tab — so the
-- document has to be able to say which room it was, exactly as table_id says
-- which table. Without this the bill could only fall back to "Counter /
-- takeaway", which is how room orders came to share the counter's bill.
IF COL_LENGTH('dbo.invoices', 'room_id') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD room_id BIGINT NULL REFERENCES dbo.rooms(id)');

-- Marks an order as billed. This is what stops a second "close table" sweeping
-- the same orders onto a second document, and what a void puts back.
IF COL_LENGTH('dbo.food_orders', 'invoice_id') IS NULL
    EXEC('ALTER TABLE dbo.food_orders ADD invoice_id BIGINT NULL REFERENCES dbo.invoices(id)');

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_food_orders_invoice' AND object_id = OBJECT_ID('dbo.food_orders'))
    EXEC('CREATE INDEX ix_food_orders_invoice ON dbo.food_orders(invoice_id) WHERE invoice_id IS NOT NULL');

-- Records which invoice a void released the order from, purely for display —
-- so a voided food bill still shows its items and guest name in the bills
-- list and detail view instead of looking emptied out. Nothing that decides
-- whether an order is billed reads this column; invoice_id IS NULL still
-- means exactly what it always meant.
IF COL_LENGTH('dbo.food_orders', 'voided_invoice_id') IS NULL
    EXEC('ALTER TABLE dbo.food_orders ADD voided_invoice_id BIGINT NULL REFERENCES dbo.invoices(id)');

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_food_orders_voided_invoice' AND object_id = OBJECT_ID('dbo.food_orders'))
    EXEC('CREATE INDEX ix_food_orders_voided_invoice ON dbo.food_orders(voided_invoice_id) WHERE voided_invoice_id IS NOT NULL');

-- ---------------------------------------------------------------------------
-- Portions (half plate / full plate)
-- ---------------------------------------------------------------------------
-- This replaces the v1 rule recorded above dbo.menu_items, that half and full
-- plates are two separate rows. They were, and a lodge with 40 curries ended up
-- with 80 dishes whose names all ended in "(Half)". What follows keeps the part
-- of that rule that mattered — an order line is still one row carrying one
-- price, resolved from one database row, with no arithmetic between the menu
-- and the kitchen ticket. Only *which* row the price comes from has changed.
--
-- Sizes are typed onto the dish. There is deliberately no shared "Half / Full"
-- definition to pick from first: a kitchen offers a half plate of some curries
-- and not others, at prices that have nothing to do with each other, so a
-- shared list would only have saved typing two short words while adding a step
-- before every dish could be priced.
IF OBJECT_ID('dbo.menu_item_portions', 'U') IS NULL
CREATE TABLE dbo.menu_item_portions (
    id            BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id      BIGINT NOT NULL REFERENCES dbo.lodges(id),
    item_id       BIGINT NOT NULL REFERENCES dbo.menu_items(id),
    label         NVARCHAR(60) NOT NULL,
    price         DECIMAL(10,2) NOT NULL
        CONSTRAINT ck_menu_item_portions_price CHECK (price >= 0),
    is_available  BIT NOT NULL DEFAULT 1,
    sort_order    INT NOT NULL DEFAULT 0,
    created_at    DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_menu_item_portions UNIQUE (item_id, label)
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_menu_item_portions_item' AND object_id = OBJECT_ID('dbo.menu_item_portions'))
CREATE INDEX ix_menu_item_portions_item ON dbo.menu_item_portions(item_id);

-- Snapshotted onto the order line beside the name, under the same rule as
-- item_name and unit_price: renaming a size tomorrow must not restate what a
-- guest was charged today. item_name is written as "Masala Dosa (Half plate)"
-- so the kitchen ticket, the bill and the reports all read correctly without
-- knowing this column exists; portion_label is the same fact kept separately
-- for anything that wants to group by size.
IF COL_LENGTH('dbo.food_order_items', 'portion_label') IS NULL
    EXEC('ALTER TABLE dbo.food_order_items ADD portion_label NVARCHAR(60) NULL');

IF COL_LENGTH('dbo.food_order_items', 'menu_item_portion_id') IS NULL
    EXEC('ALTER TABLE dbo.food_order_items ADD menu_item_portion_id BIGINT NULL REFERENCES dbo.menu_item_portions(id)');

-- A cook ticks each dish off as it leaves the pan, and the order can only be
-- called ready once every line is ticked. Kept on the row rather than in the
-- screen's own state because the queue is polled and a busy kitchen works one
-- order from two tablets: a tick held in React would be wiped by the next
-- poll and would never reach the second screen at all.
IF COL_LENGTH('dbo.food_order_items', 'ready_at') IS NULL
    EXEC('ALTER TABLE dbo.food_order_items ADD ready_at DATETIMEOFFSET NULL');

-- Who accepted a guest QR order into the queue (see migration 103).
IF COL_LENGTH('dbo.food_orders', 'accepted_by') IS NULL
    EXEC('ALTER TABLE dbo.food_orders ADD accepted_by BIGINT NULL REFERENCES dbo.users(id)');

-- Food charged to the guest's room bill (see migration 106).
IF COL_LENGTH('dbo.food_orders', 'on_room_bill') IS NULL
    EXEC('ALTER TABLE dbo.food_orders ADD on_room_bill BIT NOT NULL CONSTRAINT df_food_orders_on_room_bill DEFAULT 0');

-- Per-dish hand-over by the captain (see migration 102).
IF COL_LENGTH('dbo.food_order_items', 'delivered_at') IS NULL
    EXEC('ALTER TABLE dbo.food_order_items ADD delivered_at DATETIMEOFFSET NULL');

-- ---------------------------------------------------------------------------
-- Retiring the first cut of portions
-- ---------------------------------------------------------------------------
-- Portions first shipped routed through reusable "portion sets": a lodge
-- defined "Half / Full" once and each dish pointed at it. It was one step more
-- than the job needed. This unwinds that shape wherever it was applied.
--
-- Prices are carried across, not dropped. The label each price was recorded
-- against lives in portion_set_options, so it is copied onto the price row
-- before those tables go — a dish already priced at half and full keeps both.
IF COL_LENGTH('dbo.menu_item_portions', 'set_option_id') IS NOT NULL
BEGIN
    IF COL_LENGTH('dbo.menu_item_portions', 'label') IS NULL
        EXEC('ALTER TABLE dbo.menu_item_portions ADD label NVARCHAR(60) NULL');

    IF COL_LENGTH('dbo.menu_item_portions', 'sort_order') IS NULL
        EXEC('ALTER TABLE dbo.menu_item_portions ADD sort_order INT NOT NULL CONSTRAINT df_menu_item_portions_sort DEFAULT 0');

    EXEC('
        UPDATE p SET p.label = o.label, p.sort_order = o.sort_order
        FROM dbo.menu_item_portions p
        JOIN dbo.portion_set_options o ON o.id = p.set_option_id
        WHERE p.label IS NULL
    ');

    -- A price row whose set option had already been deleted has no label to
    -- carry across and nothing left to mean.
    EXEC('DELETE FROM dbo.menu_item_portions WHERE label IS NULL');
    EXEC('ALTER TABLE dbo.menu_item_portions ALTER COLUMN label NVARCHAR(60) NOT NULL');

    -- The old uniqueness was (item_id, set_option_id) and has to go before the
    -- column it names can be dropped.
    IF EXISTS (SELECT 1 FROM sys.key_constraints WHERE name = 'uq_menu_item_portions' AND parent_object_id = OBJECT_ID('dbo.menu_item_portions'))
        EXEC('ALTER TABLE dbo.menu_item_portions DROP CONSTRAINT uq_menu_item_portions');

    DECLARE @portionFk NVARCHAR(200);
    SELECT @portionFk = name FROM sys.foreign_keys
    WHERE parent_object_id = OBJECT_ID('dbo.menu_item_portions')
      AND referenced_object_id = OBJECT_ID('dbo.portion_set_options');
    IF @portionFk IS NOT NULL
        EXEC('ALTER TABLE dbo.menu_item_portions DROP CONSTRAINT ' + @portionFk);

    EXEC('ALTER TABLE dbo.menu_item_portions DROP COLUMN set_option_id');
    EXEC('ALTER TABLE dbo.menu_item_portions ADD CONSTRAINT uq_menu_item_portions UNIQUE (item_id, label)');
END

IF COL_LENGTH('dbo.menu_items', 'portion_set_id') IS NOT NULL
BEGIN
    DECLARE @itemFk NVARCHAR(200);
    SELECT @itemFk = name FROM sys.foreign_keys
    WHERE parent_object_id = OBJECT_ID('dbo.menu_items')
      AND referenced_object_id = OBJECT_ID('dbo.portion_sets');
    IF @itemFk IS NOT NULL
        EXEC('ALTER TABLE dbo.menu_items DROP CONSTRAINT ' + @itemFk);

    EXEC('ALTER TABLE dbo.menu_items DROP COLUMN portion_set_id');
END

IF OBJECT_ID('dbo.portion_set_options', 'U') IS NOT NULL DROP TABLE dbo.portion_set_options;
IF OBJECT_ID('dbo.portion_sets', 'U') IS NOT NULL DROP TABLE dbo.portion_sets;

-- ---------------------------------------------------------------------------
-- Late checkout
-- ---------------------------------------------------------------------------
-- lodges.checkin_mode has been recorded since registration but never computed
-- with. These columns are what finally make it load-bearing: a NIGHT_BASED
-- property checks out at check_out_time on the departure date, and a HOUR_24
-- one checks out 24 hours per night after the guest actually walked in. Once
-- there is a deadline there can be a charge for missing it.
--
-- The policy is three numbers over a grace period, which is how a lodge
-- actually prices this out loud: nothing for the first hour, half a night if
-- they are out by the afternoon, a whole night if they are not. Percentages
-- rather than rupees so a suite and a single room scale on their own tariff.
IF COL_LENGTH('dbo.lodges', 'check_out_time') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD check_out_time TIME(0) NOT NULL CONSTRAINT df_lodges_check_out_time DEFAULT ''11:00:00''');

-- The CYCLE mode (migration 044): check in from check_in_time, out by
-- check_out_time, and every checkout-time boundary the stay crosses is a whole
-- night. check_in_time is what the desk quotes; the arithmetic only needs the
-- checkout time.
IF COL_LENGTH('dbo.lodges', 'check_in_time') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD check_in_time TIME(0) NOT NULL CONSTRAINT df_lodges_check_in_time DEFAULT ''11:00:00''');

-- The HYBRID mode (migration 155): arrivals between early_arrival_from (NULL =
-- any time) and check_in_time get 24 hours from arrival; later arrivals go by
-- the fixed check_out_time.
IF COL_LENGTH('dbo.lodges', 'early_arrival_from') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD early_arrival_from TIME(0) NULL');

IF COL_LENGTH('dbo.lodges', 'late_grace_minutes') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD late_grace_minutes INT NOT NULL CONSTRAINT df_lodges_late_grace DEFAULT 60');

IF COL_LENGTH('dbo.lodges', 'late_half_day_percent') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD late_half_day_percent DECIMAL(5,2) NOT NULL CONSTRAINT df_lodges_late_half DEFAULT 50');

IF COL_LENGTH('dbo.lodges', 'late_full_day_after_minutes') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD late_full_day_after_minutes INT NOT NULL CONSTRAINT df_lodges_late_full_after DEFAULT 360');

IF COL_LENGTH('dbo.lodges', 'late_full_day_percent') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD late_full_day_percent DECIMAL(5,2) NOT NULL CONSTRAINT df_lodges_late_full DEFAULT 100');

-- What reception actually decided, not what the policy suggested — the whole
-- point of the prompt is that a receptionist can waive it for a guest whose
-- taxi was late. Zero is a real answer and means "waived", which is why this
-- is NOT NULL DEFAULT 0 rather than nullable.
IF COL_LENGTH('dbo.bookings', 'late_checkout_charge') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD late_checkout_charge DECIMAL(10,2) NOT NULL CONSTRAINT df_bookings_late_charge DEFAULT 0');

-- How far past the deadline they actually were, frozen at checkout. Kept
-- because the charge alone doesn't say whether ₹0 was a waiver or an on-time
-- departure, and that is the first question anyone asks of a disputed bill.
IF COL_LENGTH('dbo.bookings', 'late_checkout_minutes') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD late_checkout_minutes INT NULL');

-- Snapshotted onto the invoice under the same rule as every other amount on
-- it: an issued bill is immutable, so it cannot be reprinted by reading the
-- booking back and hoping nobody edited it since.
IF COL_LENGTH('dbo.invoices', 'late_checkout_charge') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD late_checkout_charge DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_late_charge DEFAULT 0');

-- Free-text extra room charges the desk adds at billing (JSON [{label, amount}]).
-- Their total is carried inside room_subtotal, taxed as part of the room supply.
IF COL_LENGTH('dbo.invoices', 'extra_charges') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD extra_charges NVARCHAR(MAX) NULL');

-- ---------------------------------------------------------------------------
-- Concessions and discounts
-- ---------------------------------------------------------------------------
-- Two different decisions, taken by two different people at two different
-- moments, so they are two columns and not one.
--
-- bookings.discount_amount is the concession reception agreed at the desk,
-- once, on the whole stay after every extra was on it. It replaces the old
-- base_price_override (still read, never written now, so stays booked at a
-- negotiated rate keep pricing at it): haggling happens over the total a guest
-- is quoted, not over the per-night rate that total was built from. It is
-- spread back across the nights in nightly_breakdown so billing keeps taxing
-- each night on what was actually charged for it.
IF COL_LENGTH('dbo.bookings', 'discount_amount') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD discount_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_bookings_discount DEFAULT 0');

-- invoices.discount_amount is the billing desk's own reduction, decided when
-- the document is written and applied to everything on it — room, overstay and
-- food alike. Snapshotted here like every other amount on an issued bill.
-- The percentage is stored alongside rather than recomputed, because it is
-- what was agreed with the guest ("10% off") and the amount is what that came
-- to; round-off would otherwise make the printed percentage drift.
IF COL_LENGTH('dbo.invoices', 'discount_amount') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD discount_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_discount DEFAULT 0');

IF COL_LENGTH('dbo.invoices', 'discount_percent') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD discount_percent DECIMAL(5,2) NOT NULL CONSTRAINT df_invoices_discount_pct DEFAULT 0');

-- Why the discount was given, printed beside it (migration 045). Nullable:
-- bills issued before it existed print as they always did.
IF COL_LENGTH('dbo.invoices', 'discount_reason') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD discount_reason NVARCHAR(100) NULL');

-- ---------------------------------------------------------------------------
-- Kitchen raw material inventory
-- ---------------------------------------------------------------------------
-- What the kitchen buys, what each dish eats, and a ledger tying the two
-- together. Stock falls when a cook ticks a dish off as it leaves the pan —
-- see applyOrderItemStock in inventory.service.js.
--
-- No unit conversion anywhere in this feature. A material is stocked, counted
-- and cooked in exactly one unit, chosen when it is created: a kitchen that
-- wants to think in grams stocks grams. Conversion would mean a factor table,
-- a rounding rule per material and a whole class of "why is my rice 0.4kg out"
-- questions, to save the owner picking G instead of KG once.
IF OBJECT_ID('dbo.raw_materials', 'U') IS NULL
CREATE TABLE dbo.raw_materials (
    id                   BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id             BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name                 NVARCHAR(120) NOT NULL,
    unit                 NVARCHAR(4) NOT NULL
        CONSTRAINT ck_raw_materials_unit CHECK (unit IN ('KG', 'G', 'L', 'ML', 'PCS')),
    -- What the thing *is*, so a store cupboard of seventy-odd lines reads as
    -- half a dozen short lists instead of one long one. A fixed set rather
    -- than a per-lodge table: it is a shelf label, not a business decision,
    -- and every kitchen sorts its store room roughly this way.
    --
    -- OTHER is the fallback and is why this could be added to a table that
    -- already had rows — anything uncategorised lands there and sorts last.
    category             NVARCHAR(12) NOT NULL DEFAULT 'OTHER'
        CONSTRAINT ck_raw_materials_category CHECK (category IN
            ('GRAINS', 'BAKERY', 'PRODUCE', 'PROTEIN', 'STAPLES', 'SPICES', 'BOTTLED', 'OTHER')),
    -- Deliberately has no `>= 0` check. A cook ticking off a dish must never be
    -- blocked by a stale count — the food is already made by then — so stock is
    -- allowed to go negative, and a negative reading is the signal to the owner
    -- that the book count has drifted from the shelf. Clamping at zero would
    -- hide exactly the number they need to correct it by.
    quantity             DECIMAL(12,3) NOT NULL DEFAULT 0,
    low_stock_threshold  DECIMAL(12,3) NOT NULL DEFAULT 0
        CONSTRAINT ck_raw_materials_threshold CHECK (low_stock_threshold >= 0),
    is_active            BIT NOT NULL DEFAULT 1,
    created_at           DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_raw_materials_lodge_name UNIQUE (lodge_id, name)
);

-- The same column again for store cupboards that were created before it
-- existed. Their rows take the OTHER default and are re-categorised by the
-- seed script, or by hand on the Inventory tab.
IF COL_LENGTH('dbo.raw_materials', 'category') IS NULL
    EXEC('ALTER TABLE dbo.raw_materials ADD category NVARCHAR(12) NOT NULL
          CONSTRAINT df_raw_materials_category DEFAULT ''OTHER''
          CONSTRAINT ck_raw_materials_category CHECK (category IN
            (''GRAINS'', ''BAKERY'', ''PRODUCE'', ''PROTEIN'', ''STAPLES'', ''SPICES'', ''BOTTLED'', ''OTHER''))');

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_raw_materials_lodge' AND object_id = OBJECT_ID('dbo.raw_materials'))
CREATE INDEX ix_raw_materials_lodge ON dbo.raw_materials(lodge_id, is_active);

-- One ingredient line of one dish: "a full plate of Masala Dosa eats 180 g of
-- rice". quantity is per single serving, in the material's own unit, and is
-- multiplied by the order line's quantity at cook time.
--
-- portion_id NULL means the line applies to the dish whatever size was ordered.
-- A dish may therefore be described either way: per size where a half plate
-- genuinely eats less, or once at dish level where it doesn't. Resolution is
-- "per-size rows if this size has any, otherwise the dish-level rows" — there
-- is no flag saying which mode a dish is in, for the same reason portions
-- themselves have none. Having the rows *is* the mode.
--
-- SQL Server treats NULLs as equal for uniqueness, which is what's wanted here:
-- it permits one dish-level row per material alongside one row per size.
IF OBJECT_ID('dbo.menu_item_recipes', 'U') IS NULL
CREATE TABLE dbo.menu_item_recipes (
    id           BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id     BIGINT NOT NULL REFERENCES dbo.lodges(id),
    item_id      BIGINT NOT NULL REFERENCES dbo.menu_items(id),
    portion_id   BIGINT NULL REFERENCES dbo.menu_item_portions(id),
    material_id  BIGINT NOT NULL REFERENCES dbo.raw_materials(id),
    quantity     DECIMAL(12,3) NOT NULL
        CONSTRAINT ck_menu_item_recipes_quantity CHECK (quantity > 0),
    created_at   DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_menu_item_recipes UNIQUE (item_id, portion_id, material_id)
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_menu_item_recipes_item' AND object_id = OBJECT_ID('dbo.menu_item_recipes'))
CREATE INDEX ix_menu_item_recipes_item ON dbo.menu_item_recipes(item_id, portion_id);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_menu_item_recipes_material' AND object_id = OBJECT_ID('dbo.menu_item_recipes'))
CREATE INDEX ix_menu_item_recipes_material ON dbo.menu_item_recipes(material_id);

-- Every change to a material's quantity, signed, with what caused it. The
-- running quantity on raw_materials is the fast path for screens; this is the
-- record that explains it, and it is the only way anyone can answer "we bought
-- 20 kg on Tuesday, where did it go".
--
-- balance_after is written from the same UPDATE that moved the stock, so the
-- ledger reads correctly even though two cooks tick dishes off at once and the
-- rows do not arrive in a tidy order.
--
-- REVERSAL is a cook un-ticking a dish they ticked by mistake. It is a new row
-- adding the material back rather than a delete of the CONSUMPTION row: the
-- mistake is part of what happened, and a shift that was ticked wrong twice is
-- worth being able to see.
IF OBJECT_ID('dbo.stock_movements', 'U') IS NULL
CREATE TABLE dbo.stock_movements (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    material_id    BIGINT NOT NULL REFERENCES dbo.raw_materials(id),
    change_qty     DECIMAL(12,3) NOT NULL,
    balance_after  DECIMAL(12,3) NOT NULL,
    reason         NVARCHAR(12) NOT NULL 
        CONSTRAINT ck_stock_movements_reason CHECK (reason IN ('OPENING', 'PURCHASE', 'ADJUSTMENT', 'CONSUMPTION', 'REVERSAL')),
    order_id       BIGINT NULL REFERENCES dbo.food_orders(id),
    order_item_id  BIGINT NULL REFERENCES dbo.food_order_items(id),
    note           NVARCHAR(200) NULL,
    created_by     BIGINT NULL REFERENCES dbo.users(id),
    created_at     DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_stock_movements_material' AND object_id = OBJECT_ID('dbo.stock_movements'))
CREATE INDEX ix_stock_movements_material ON dbo.stock_movements(lodge_id, material_id, id DESC);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_stock_movements_order' AND object_id = OBJECT_ID('dbo.stock_movements'))
CREATE INDEX ix_stock_movements_order ON dbo.stock_movements(order_id) WHERE order_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- Parked bookings
-- ---------------------------------------------------------------------------
-- A booking reception started and got interrupted out of. Its own table rather
-- than a bookings.status = 'DRAFT', because a draft is not a booking: it holds
-- no room, it is not billable, it has no guest register entry, and it is
-- allowed to be incomplete in ways every query against dbo.bookings assumes
-- nothing ever is. Sharing the table would mean auditing every status filter in
-- the codebase and getting one wrong would put an imaginary guest on a bill.
--
-- Crucially it does NOT block availability. Two people can draft the same room
-- for the same nights, and a real booking will take it from under both — which
-- is correct, because nothing has been agreed with anybody yet. The tape chart
-- shows drafts so the desk can see what is pending, not to reserve anything.
--
-- payload is the whole booking form as the screen holds it, so reopening a
-- draft restores every answer including the ones that have no column here.
-- room_id, the dates and the guest name are lifted out of it only so the chart
-- and the drafts list can render without parsing JSON per row.
IF OBJECT_ID('dbo.booking_drafts', 'U') IS NULL
CREATE TABLE dbo.booking_drafts (
    id              BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id        BIGINT NOT NULL REFERENCES dbo.lodges(id),
    -- NULL until reception has picked one; such a draft simply doesn't appear
    -- on the chart, since there is no row to draw it against.
    room_id         BIGINT NULL REFERENCES dbo.rooms(id),
    check_in_date   DATE NULL,
    check_out_date  DATE NULL,
    guest_name      NVARCHAR(200) NULL,
    payload         NVARCHAR(MAX) NOT NULL
        CONSTRAINT ck_booking_drafts_payload CHECK (ISJSON(payload) = 1),
    created_by      BIGINT NULL REFERENCES dbo.users(id),
    created_at      DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    updated_at      DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_booking_drafts_lodge' AND object_id = OBJECT_ID('dbo.booking_drafts'))
CREATE INDEX ix_booking_drafts_lodge ON dbo.booking_drafts(lodge_id, updated_at DESC);

-- The chart asks "which drafts touch these nights", the same overlap question
-- the tape chart asks of bookings.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_booking_drafts_dates' AND object_id = OBJECT_ID('dbo.booking_drafts'))
CREATE INDEX ix_booking_drafts_dates ON dbo.booking_drafts(lodge_id, check_in_date, check_out_date) WHERE room_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- Transaction references for money that didn't arrive as cash
-- ---------------------------------------------------------------------------
-- A UPI or card payment leaves a number on both sides — the guest's app and
-- the property's settlement statement — and reconciling the two at month end
-- is impossible without it recorded against the stay. Cash leaves no such
-- trail and needs none, which is why these are nullable rather than required
-- columns: the requirement is on the payment method, and lives in the schemas.
--
-- NVARCHAR(64): a UPI transaction id is 12 digits, an RRN 12, a card auth code
-- 6, and gateway references run longer. Wide enough for all of them without
-- inviting a paragraph.
IF COL_LENGTH('dbo.bookings', 'advance_reference') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD advance_reference NVARCHAR(64) NULL');

IF COL_LENGTH('dbo.invoices', 'balance_reference') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD balance_reference NVARCHAR(64) NULL');

-- ---------------------------------------------------------------------------
-- What happened to the money when a stay was cancelled (055). What the desk
-- gave back, what it kept as the cancellation charge, why, and when. Refund
-- plus charge equals the advance held at the moment of cancellation; both
-- stay NULL on a cancellation that never settled the question — NULL means
-- "not settled", not "kept nothing". cancelled_at dates the charge as income
-- of the day the stay fell through, which is the day the cash-basis report
-- files it under.
IF COL_LENGTH('dbo.bookings', 'cancel_reason') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD cancel_reason NVARCHAR(200) NULL');
IF COL_LENGTH('dbo.bookings', 'refund_amount') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD refund_amount DECIMAL(10,2) NULL');
IF COL_LENGTH('dbo.bookings', 'cancellation_charge') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD cancellation_charge DECIMAL(10,2) NULL');
IF COL_LENGTH('dbo.bookings', 'cancelled_at') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD cancelled_at DATETIMEOFFSET NULL');
-- How the refund went back (056) — the same three tenders the advance uses.
-- NULL alongside a refund means "not recorded", not "cash".
IF COL_LENGTH('dbo.bookings', 'refund_payment_method') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD refund_payment_method NVARCHAR(20) NULL
            CONSTRAINT ck_bookings_refund_method
            CHECK (refund_payment_method IN (''CASH'', ''UPI'', ''CARD''))');
-- How a cancellation charge was collected when there was no advance to keep
-- it from (057). A kept-from-advance charge has no tender of its own; a
-- charge on a stay with no advance is money taken at the desk while
-- cancelling, and this is how it arrived.
IF COL_LENGTH('dbo.bookings', 'cancellation_charge_payment_method') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD cancellation_charge_payment_method NVARCHAR(20) NULL
            CONSTRAINT ck_bookings_charge_method
            CHECK (cancellation_charge_payment_method IN (''CASH'', ''UPI'', ''CARD''))');

-- When the "your stay is coming up" WhatsApp reminder went out for this
-- booking (136) — NULL means "not sent yet". Set once, the first (and only)
-- time sendDueStayReminders fires for this booking, so the daily sweep never
-- sends the same guest the same reminder twice.
IF COL_LENGTH('dbo.bookings', 'reminder_sent_at') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD reminder_sent_at DATETIMEOFFSET NULL');

-- ---------------------------------------------------------------------------
-- The advance-receipt number series
-- ---------------------------------------------------------------------------
-- Advance receipts run on their own sequence so the tax-invoice numbering stays
-- gapless — an advance taken today and a bill cut next week must not interleave
-- in one series. Widening the CHECK is the whole change; the allocator in
-- billing.service.js already takes the series type as a parameter.
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_invoice_series_type')
ALTER TABLE dbo.invoice_series DROP CONSTRAINT ck_invoice_series_type;

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_invoice_series_type')
ALTER TABLE dbo.invoice_series ADD CONSTRAINT ck_invoice_series_type
    CHECK (series_type IN ('GST', 'NON_GST', 'ADVANCE'));

-- ---------------------------------------------------------------------------
-- Owner-chosen document serials, with no prefix
-- ---------------------------------------------------------------------------
-- Bills used to go out as "INV-1" / "RCT-1" / "ADV-1", a prefix the code chose.
-- Properties number their bills to match the books they already keep, so the
-- prefix is empty by default and the starting serial is the owner's to set
-- (see billing/series.service.js).
--
-- Numbers already issued are never rewritten: invoice_number and receipt_number
-- hold the string that was printed and handed to a guest.
UPDATE dbo.invoice_series SET prefix = N'' WHERE prefix <> N'';

IF NOT EXISTS (
    SELECT 1 FROM sys.default_constraints WHERE name = 'df_invoice_series_prefix'
)
BEGIN
    DECLARE @df_prefix SYSNAME;
    SELECT @df_prefix = name FROM sys.default_constraints
    WHERE parent_object_id = OBJECT_ID('dbo.invoice_series')
      AND COL_NAME(parent_object_id, parent_column_id) = 'prefix';
    IF @df_prefix IS NOT NULL
        EXEC('ALTER TABLE dbo.invoice_series DROP CONSTRAINT ' + @df_prefix);
    ALTER TABLE dbo.invoice_series
        ADD CONSTRAINT df_invoice_series_prefix DEFAULT N'' FOR prefix;
END;

-- Nothing previously stopped two documents sharing a number — the only unique
-- index on dbo.invoices is uq_invoices_booking_active, which limits a booking
-- to one active invoice and says nothing about the number. Survivable while the
-- counter was untouchable; not once the serial can be set by hand.
--
-- Scoped per lodge, and covering VOID rows as well as ISSUED: a voided number
-- is spent, and GST expects the void to stay visible in the series rather than
-- the number being handed to a different guest.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_invoices_lodge_number' AND object_id = OBJECT_ID('dbo.invoices'))
    CREATE UNIQUE INDEX uq_invoices_lodge_number ON dbo.invoices(lodge_id, invoice_number);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_advance_receipts_lodge_number' AND object_id = OBJECT_ID('dbo.advance_receipts'))
    CREATE UNIQUE INDEX uq_advance_receipts_lodge_number ON dbo.advance_receipts(lodge_id, receipt_number);

-- ---------------------------------------------------------------------------
-- Several beds in one room
-- ---------------------------------------------------------------------------
-- bed_size holds one enum, so a family room with a double and two singles could
-- only record whichever the desk picked. The full list lives here as JSON;
-- bed_size stays, derived from the first entry, because the public room-type
-- page, the booking chip, the price simulator and the room card all read it.
IF COL_LENGTH('dbo.rooms', 'beds') IS NULL
    EXEC('ALTER TABLE dbo.rooms ADD beds NVARCHAR(MAX) NULL');

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_rooms_beds_json')
    EXEC('ALTER TABLE dbo.rooms ADD CONSTRAINT ck_rooms_beds_json
          CHECK (beds IS NULL OR ISJSON(beds) = 1)');

UPDATE dbo.rooms
SET beds = '[{"size":"' + bed_size + '","count":1}]'
WHERE beds IS NULL AND bed_size IS NOT NULL;

-- ---------------------------------------------------------------------------
-- What an extra was agreed to cost on this booking, per night
-- ---------------------------------------------------------------------------
-- Extras were costed by joining live to switchable_charges.charge_per_night, so
-- reception could not negotiate one and — silently — raising a lodge price
-- repriced every booking ever taken, printed bills included.
--
-- The amount is for the whole line per night, not per unit: the desk agrees
-- "₹100 for the extra beds", and 100 split three ways is 33.33, which
-- multiplies back to 99.99 and leaves a stray paisa on the bill.
IF COL_LENGTH('dbo.booking_switchable_charges', 'agreed_amount') IS NULL
    EXEC('ALTER TABLE dbo.booking_switchable_charges ADD agreed_amount DECIMAL(10,2) NULL');

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_booking_switchable_charges_agreed_amount')
    EXEC('ALTER TABLE dbo.booking_switchable_charges ADD CONSTRAINT ck_booking_switchable_charges_agreed_amount
          CHECK (agreed_amount IS NULL OR agreed_amount >= 0)');

-- ---------------------------------------------------------------------------
-- Event bookings (migration 046)
-- ---------------------------------------------------------------------------
-- A hall, lawn or terrace let out for a birthday, wedding, reception or
-- corporate function. See migrations/046_event_bookings.sql for the reasoning
-- behind each table; this is the same DDL folded in so a database built from
-- nothing matches one migrated forward.

-- Not every property has a hall to let: a fifth capability bit.
IF COL_LENGTH('dbo.lodges', 'has_events') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD has_events BIT NOT NULL CONSTRAINT df_lodges_has_events DEFAULT 0');

-- Asset inventory and expense tracking (migration 087): add-ons like Events
-- rather than something every property gets for free. Default 0 so an
-- existing lodge is unaffected until staff switches one on for it.
IF COL_LENGTH('dbo.lodges', 'has_assets') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD has_assets BIT NOT NULL CONSTRAINT df_lodges_has_assets DEFAULT 0');
IF COL_LENGTH('dbo.lodges', 'has_expenses') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD has_expenses BIT NOT NULL CONSTRAINT df_lodges_has_expenses DEFAULT 0');

-- The spaces a property lets. The diary and the clash check are per venue.
IF OBJECT_ID('dbo.event_venues', 'U') IS NULL
CREATE TABLE dbo.event_venues (
    id            BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id      BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name          NVARCHAR(100) NOT NULL,
    capacity_pax  INT NULL,
    -- Per slot, GST-inclusive.
    base_charge   DECIMAL(10,2) NOT NULL CONSTRAINT df_event_venues_base_charge DEFAULT 0,
    is_active     BIT NOT NULL CONSTRAINT df_event_venues_active DEFAULT 1,
    created_at    DATETIMEOFFSET NOT NULL CONSTRAINT df_event_venues_created DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_event_venues_lodge_name UNIQUE (lodge_id, name)
);

-- A venue's rate card: several ways to hire the same space. HOUR is priced per
-- hour, DAY per day, BLOCK is one flat price for block_hours hours ("4 hours
-- only"). event_venues.base_charge stays as the legacy per-day default for a
-- venue with no card.
IF OBJECT_ID('dbo.event_venue_rates', 'U') IS NULL
CREATE TABLE dbo.event_venue_rates (
    id           BIGINT IDENTITY(1,1) PRIMARY KEY,
    venue_id     BIGINT NOT NULL REFERENCES dbo.event_venues(id),
    label        NVARCHAR(60) NOT NULL,
    rate_type    NVARCHAR(5) NOT NULL
        CONSTRAINT ck_event_venue_rates_type CHECK (rate_type IN ('HOUR', 'DAY', 'BLOCK')),
    amount       DECIMAL(10,2) NOT NULL CONSTRAINT ck_event_venue_rates_amount CHECK (amount >= 0),
    block_hours  DECIMAL(5,2) NULL,
    sort_order   INT NOT NULL CONSTRAINT df_event_venue_rates_sort DEFAULT 0,
    created_at   DATETIMEOFFSET NOT NULL CONSTRAINT df_event_venue_rates_created DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT ck_event_venue_rates_block CHECK (
        (rate_type = 'BLOCK' AND block_hours > 0) OR (rate_type <> 'BLOCK' AND block_hours IS NULL)
    ),
    CONSTRAINT uq_event_venue_rates_label UNIQUE (venue_id, label)
);

-- Photos of a venue, up to six, kept the way room_images are.
IF OBJECT_ID('dbo.event_venue_images', 'U') IS NULL
CREATE TABLE dbo.event_venue_images (
    id          BIGINT IDENTITY(1,1) PRIMARY KEY,
    venue_id    BIGINT NOT NULL REFERENCES dbo.event_venues(id),
    filename    NVARCHAR(255) NOT NULL,
    sort_order  INT NOT NULL CONSTRAINT df_event_venue_images_sort DEFAULT 0,
    created_at  DATETIMEOFFSET NOT NULL CONSTRAINT df_event_venue_images_created DEFAULT SYSDATETIMEOFFSET()
);

IF NOT EXISTS (
    SELECT 1 FROM sys.indexes WHERE name = 'ix_event_venue_images_venue' AND object_id = OBJECT_ID('dbo.event_venue_images')
)
    CREATE INDEX ix_event_venue_images_venue ON dbo.event_venue_images(venue_id);

-- Decoration, DJ, mandap, extra chairs: the catalogue a function is sold from.
IF OBJECT_ID('dbo.event_addons', 'U') IS NULL
CREATE TABLE dbo.event_addons (
    id              BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id        BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name            NVARCHAR(100) NOT NULL,
    default_amount  DECIMAL(10,2) NOT NULL CONSTRAINT df_event_addons_amount DEFAULT 0,
    is_per_unit     BIT NOT NULL CONSTRAINT df_event_addons_per_unit DEFAULT 0,
    is_active       BIT NOT NULL CONSTRAINT df_event_addons_active DEFAULT 1,
    created_at      DATETIMEOFFSET NOT NULL CONSTRAINT df_event_addons_created DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_event_addons_lodge_name UNIQUE (lodge_id, name)
);

-- One function, from the first call to the settled bill. Time is a real
-- range (a wedding runs 6 pm to 1 am). Only CONFIRMED blocks the venue.
IF OBJECT_ID('dbo.event_bookings', 'U') IS NULL
CREATE TABLE dbo.event_bookings (
    id                  BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id            BIGINT NOT NULL REFERENCES dbo.lodges(id),
    venue_id            BIGINT NOT NULL REFERENCES dbo.event_venues(id),
    event_type          NVARCHAR(20) NOT NULL
        CONSTRAINT ck_event_bookings_type
        CHECK (event_type IN ('BIRTHDAY', 'WEDDING', 'RECEPTION', 'ENGAGEMENT', 'CORPORATE', 'OTHER')),
    title               NVARCHAR(200) NOT NULL,
    organiser_name      NVARCHAR(200) NOT NULL,
    organiser_phone     NVARCHAR(20) NOT NULL,
    organiser_alt_phone NVARCHAR(20) NULL,
    start_at            DATETIMEOFFSET NOT NULL,
    end_at              DATETIMEOFFSET NOT NULL,
    slot                NVARCHAR(10) NOT NULL
        CONSTRAINT ck_event_bookings_slot CHECK (slot IN ('MORNING', 'EVENING', 'FULL_DAY', 'CUSTOM')),
    expected_pax        INT NOT NULL CONSTRAINT ck_event_bookings_expected CHECK (expected_pax >= 0),
    guaranteed_pax      INT NOT NULL CONSTRAINT df_event_bookings_guaranteed DEFAULT 0,
    final_pax           INT NULL,
    venue_charge        DECIMAL(10,2) NOT NULL CONSTRAINT df_event_bookings_venue_charge DEFAULT 0,
    per_plate_rate      DECIMAL(10,2) NOT NULL CONSTRAINT df_event_bookings_plate DEFAULT 0,
    catering_amount     DECIMAL(10,2) NOT NULL CONSTRAINT df_event_bookings_catering DEFAULT 0,
    addons_total        DECIMAL(10,2) NOT NULL CONSTRAINT df_event_bookings_addons DEFAULT 0,
    discount_amount     DECIMAL(10,2) NOT NULL CONSTRAINT df_event_bookings_discount DEFAULT 0,
    discount_reason     NVARCHAR(100) NULL,
    total_amount        DECIMAL(10,2) NOT NULL CONSTRAINT df_event_bookings_total DEFAULT 0,
    pricing_breakdown   NVARCHAR(MAX) NULL
        CONSTRAINT ck_event_bookings_breakdown_json CHECK (pricing_breakdown IS NULL OR ISJSON(pricing_breakdown) = 1),
    advance_amount      DECIMAL(10,2) NULL,
    advance_payment_method NVARCHAR(20) NULL
        CONSTRAINT ck_event_bookings_advance_method CHECK (advance_payment_method IN ('CASH', 'UPI', 'CARD')),
    menu_notes          NVARCHAR(MAX) NULL,
    setup_notes         NVARCHAR(MAX) NULL,
    schedule_notes      NVARCHAR(MAX) NULL,
    -- Rooms wanted alongside the function: how many, which nights (rooms_to
    -- is the leaving morning, exclusive, as a stay's check_out_date is), and
    -- a note. A need recorded, not a booking made — the stay is booked from
    -- the tape chart and billed as accommodation. Catering has no flag of its
    -- own: per_plate_rate = 0 is "no catering".
    rooms_required      BIT NOT NULL CONSTRAINT df_event_bookings_rooms_required DEFAULT 0,
    rooms_count         INT NULL,
    rooms_from          DATE NULL,
    rooms_to            DATE NULL,
    rooms_notes         NVARCHAR(500) NULL,
    status              NVARCHAR(10) NOT NULL CONSTRAINT df_event_bookings_status DEFAULT 'DRAFT'
        CONSTRAINT ck_event_bookings_status
        CHECK (status IN ('DRAFT', 'CONFIRMED', 'SETTLED', 'CANCELLED')),
    cancel_reason       NVARCHAR(200) NULL,
    refund_amount       DECIMAL(10,2) NULL,
    created_by          BIGINT NULL REFERENCES dbo.users(id),
    created_at          DATETIMEOFFSET NOT NULL CONSTRAINT df_event_bookings_created DEFAULT SYSDATETIMEOFFSET(),
    updated_at          DATETIMEOFFSET NOT NULL CONSTRAINT df_event_bookings_updated DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT ck_event_bookings_range CHECK (end_at > start_at)
);

IF COL_LENGTH('dbo.event_bookings', 'rooms_required') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD rooms_required BIT NOT NULL CONSTRAINT df_event_bookings_rooms_required DEFAULT 0');
IF COL_LENGTH('dbo.event_bookings', 'rooms_count') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD rooms_count INT NULL');
IF COL_LENGTH('dbo.event_bookings', 'rooms_from') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD rooms_from DATE NULL');
IF COL_LENGTH('dbo.event_bookings', 'rooms_to') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD rooms_to DATE NULL');
IF COL_LENGTH('dbo.event_bookings', 'rooms_notes') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD rooms_notes NVARCHAR(500) NULL');

-- The half a function's cancellation always had the words for (cancel_reason,
-- refund_amount) completed with the figure it never named: the slice of the
-- advance the house kept, and when the cancellation happened (055). Same NULL
-- semantics as on bookings — NULL is "not settled", not "kept nothing".
IF COL_LENGTH('dbo.event_bookings', 'cancellation_charge') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD cancellation_charge DECIMAL(10,2) NULL');
IF COL_LENGTH('dbo.event_bookings', 'cancelled_at') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD cancelled_at DATETIMEOFFSET NULL');

-- "Mark as Completed" (128): the desk says the function is over, which hands
-- the venue to housekeeping at once rather than at the booked end time. Not a
-- status — NULL just means the booked end_at decides, as before.
IF COL_LENGTH('dbo.event_bookings', 'completed_at') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD completed_at DATETIMEOFFSET NULL');
IF COL_LENGTH('dbo.event_bookings', 'completed_by') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD completed_by BIGINT NULL REFERENCES dbo.users(id)');

-- How the refund went back (091) — the same gap 056 closed for bookings.
IF COL_LENGTH('dbo.event_bookings', 'refund_payment_method') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD refund_payment_method NVARCHAR(20) NULL
            CONSTRAINT ck_event_bookings_refund_method
            CHECK (refund_payment_method IN (''CASH'', ''UPI'', ''CARD''))');

-- When the "your event is coming up" WhatsApp reminder went out (140) — the
-- same dedup NULL-means-not-sent-yet column bookings.reminder_sent_at (136)
-- gave the stay reminder sweep.
IF COL_LENGTH('dbo.event_bookings', 'reminder_sent_at') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD reminder_sent_at DATETIMEOFFSET NULL');

-- Which rate card line priced the venue, frozen at quoting. All NULL = a
-- booking from before rate cards, priced per day from venue_charge as always.
-- rate_amount is the unit amount actually used (after any desk override).
IF COL_LENGTH('dbo.event_bookings', 'rate_type') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD rate_type NVARCHAR(5) NULL
            CONSTRAINT ck_event_bookings_rate_type CHECK (rate_type IN (''HOUR'', ''DAY'', ''BLOCK''))');
IF COL_LENGTH('dbo.event_bookings', 'rate_label') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD rate_label NVARCHAR(60) NULL');
IF COL_LENGTH('dbo.event_bookings', 'rate_amount') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD rate_amount DECIMAL(10,2) NULL');
IF COL_LENGTH('dbo.event_bookings', 'rate_block_hours') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD rate_block_hours DECIMAL(5,2) NULL');

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_event_bookings_venue_time' AND object_id = OBJECT_ID('dbo.event_bookings'))
    CREATE INDEX ix_event_bookings_venue_time ON dbo.event_bookings(venue_id, start_at, end_at) INCLUDE (status);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_event_bookings_lodge_status' AND object_id = OBJECT_ID('dbo.event_bookings'))
    CREATE INDEX ix_event_bookings_lodge_status ON dbo.event_bookings(lodge_id, status, start_at);

-- What a function was sold with, at the price agreed. Snapshotted off the
-- catalogue; agreed_amount is the whole line.
IF OBJECT_ID('dbo.event_booking_addons', 'U') IS NULL
CREATE TABLE dbo.event_booking_addons (
    id                BIGINT IDENTITY(1,1) PRIMARY KEY,
    event_booking_id  BIGINT NOT NULL REFERENCES dbo.event_bookings(id),
    addon_id          BIGINT NULL REFERENCES dbo.event_addons(id),
    label             NVARCHAR(100) NOT NULL,
    quantity          INT NOT NULL CONSTRAINT df_event_booking_addons_qty DEFAULT 1
        CONSTRAINT ck_event_booking_addons_qty CHECK (quantity >= 1),
    unit_amount       DECIMAL(10,2) NOT NULL CONSTRAINT df_event_booking_addons_unit DEFAULT 0,
    agreed_amount     DECIMAL(10,2) NOT NULL
        CONSTRAINT ck_event_booking_addons_agreed CHECK (agreed_amount >= 0),
    -- An extra asked for on the day — fifty more chairs, a second mic —
    -- noted from the function's page while it is live so it reaches the
    -- bill. needs_pricing is the reminder: the desk wrote it down before a
    -- price was agreed, and the bill will not issue until one is.
    is_extra          BIT NOT NULL CONSTRAINT df_event_booking_addons_extra DEFAULT 0,
    needs_pricing     BIT NOT NULL CONSTRAINT df_event_booking_addons_unpriced DEFAULT 0,
    noted_at          DATETIMEOFFSET NULL
);

IF COL_LENGTH('dbo.event_booking_addons', 'is_extra') IS NULL
    EXEC('ALTER TABLE dbo.event_booking_addons ADD is_extra BIT NOT NULL CONSTRAINT df_event_booking_addons_extra DEFAULT 0');
IF COL_LENGTH('dbo.event_booking_addons', 'needs_pricing') IS NULL
    EXEC('ALTER TABLE dbo.event_booking_addons ADD needs_pricing BIT NOT NULL CONSTRAINT df_event_booking_addons_unpriced DEFAULT 0');
IF COL_LENGTH('dbo.event_booking_addons', 'noted_at') IS NULL
    EXEC('ALTER TABLE dbo.event_booking_addons ADD noted_at DATETIMEOFFSET NULL');

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_event_booking_addons_booking' AND object_id = OBJECT_ID('dbo.event_booking_addons'))
    CREATE INDEX ix_event_booking_addons_booking ON dbo.event_booking_addons(event_booking_id);

-- Hall hire is SAC 997212 at a flat 18%: a third supply_type. Catering with a
-- function is billed on the FOOD rate as its own line.
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_gst_slabs_supply')
    ALTER TABLE dbo.gst_slabs DROP CONSTRAINT ck_gst_slabs_supply;

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_gst_slabs_supply')
    EXEC('ALTER TABLE dbo.gst_slabs ADD CONSTRAINT ck_gst_slabs_supply
          CHECK (supply_type IN (''ACCOMMODATION'', ''FOOD'', ''VENUE''))');

EXEC('IF NOT EXISTS (SELECT 1 FROM dbo.gst_slabs WHERE supply_type = ''VENUE'')
        INSERT INTO dbo.gst_slabs (supply_type, max_amount, rate_percent, applies_to_specified, sac_code)
        VALUES (''VENUE'', NULL, 18, NULL, ''997212'')');

-- The final bill and the advance receipt hang off the same documents a stay
-- uses. On invoices, room_subtotal carries the venue side (hall plus add-ons)
-- and food_subtotal the catering; the document reads its labels from
-- event_booking_id being set.
IF COL_LENGTH('dbo.invoices', 'event_booking_id') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD event_booking_id BIGINT NULL REFERENCES dbo.event_bookings(id)');

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_invoices_event_active' AND object_id = OBJECT_ID('dbo.invoices'))
    EXEC('CREATE UNIQUE INDEX uq_invoices_event_active ON dbo.invoices(event_booking_id)
          WHERE status = ''ISSUED'' AND event_booking_id IS NOT NULL');

-- A receipt is against a stay or a function, never both and never neither.
IF EXISTS (
    SELECT 1 FROM sys.columns
    WHERE object_id = OBJECT_ID('dbo.advance_receipts') AND name = 'booking_id' AND is_nullable = 0
)
    ALTER TABLE dbo.advance_receipts ALTER COLUMN booking_id BIGINT NULL;

IF COL_LENGTH('dbo.advance_receipts', 'event_booking_id') IS NULL
    EXEC('ALTER TABLE dbo.advance_receipts ADD event_booking_id BIGINT NULL REFERENCES dbo.event_bookings(id)');

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_advance_receipts_parent')
    EXEC('ALTER TABLE dbo.advance_receipts ADD CONSTRAINT ck_advance_receipts_parent CHECK (
        (CASE WHEN booking_id IS NULL THEN 0 ELSE 1 END)
      + (CASE WHEN event_booking_id IS NULL THEN 0 ELSE 1 END) = 1)');

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_advance_receipts_event' AND object_id = OBJECT_ID('dbo.advance_receipts'))
    EXEC('CREATE INDEX ix_advance_receipts_event ON dbo.advance_receipts(event_booking_id, status)
          WHERE event_booking_id IS NOT NULL');

-- events.manage on the built-in roles (migration 047). Only where they are
-- still at their shipped defaults; a customised built-in keeps its own set.
IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'OWNER'
           AND permissions = '["rooms.manage","bookings.manage","billing.manage","guests.view","reports.view","staff.manage","food.manage","orders.manage"]')
UPDATE dbo.roles
SET permissions = '["rooms.manage","bookings.manage","billing.manage","guests.view","reports.view","staff.manage","food.manage","orders.manage","events.manage"]'
WHERE lodge_id IS NULL AND role_key = 'OWNER';

IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'RECEPTION'
           AND permissions = '["bookings.manage","billing.manage","guests.view","orders.manage"]')
UPDATE dbo.roles
SET permissions = '["bookings.manage","billing.manage","guests.view","orders.manage","events.manage"]'
WHERE lodge_id IS NULL AND role_key = 'RECEPTION';

-- ---------------------------------------------------------------------------
-- Map coordinates (migration 050)
-- ---------------------------------------------------------------------------
-- Where the property is, as a pin. The address says what to print; this says
-- where to point a map. Both set or both null, in range.
IF COL_LENGTH('dbo.lodges', 'latitude') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD latitude DECIMAL(9,6) NULL');

IF COL_LENGTH('dbo.lodges', 'longitude') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD longitude DECIMAL(9,6) NULL');

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_lodges_coordinates')
    EXEC('ALTER TABLE dbo.lodges WITH CHECK ADD CONSTRAINT ck_lodges_coordinates CHECK (
        (latitude IS NULL AND longitude IS NULL)
     OR (latitude BETWEEN -90 AND 90 AND longitude BETWEEN -180 AND 180))');

-- ---------------------------------------------------------------------------
-- Hotel logo (migration 061)
-- ---------------------------------------------------------------------------
-- Shown before the property's name in the dashboard's brand mark, and on the
-- bill masthead when the owner opts in. logo_path is relative to the uploads
-- root, not a URL, matching room/venue images. Defaults off for receipts: a
-- logo uploaded for the dashboard should not start appearing on a legal
-- document until deliberately turned on.
IF COL_LENGTH('dbo.lodges', 'logo_path') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD logo_path NVARCHAR(500) NULL');

IF COL_LENGTH('dbo.lodges', 'show_logo_on_receipt') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD show_logo_on_receipt BIT NOT NULL CONSTRAINT df_lodges_show_logo_on_receipt DEFAULT 0');

-- ---------------------------------------------------------------------------
-- Invoice closed billing (migration 063)
-- ---------------------------------------------------------------------------
-- Whether a voided invoice's booking is done being billed for good, rather
-- than going back into the "Ready to bill" queue to be reissued. VOID alone
-- never implies this — a voided function or stay reappears in the queue on
-- purpose, so a corrected bill can be reissued (see billing.service.js).
-- This is the deliberate, separate choice: set only when staff pick "also
-- remove from billing" at void time.
IF COL_LENGTH('dbo.invoices', 'closed_billing') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD closed_billing BIT NOT NULL CONSTRAINT df_invoices_closed_billing DEFAULT 0');

-- ---------------------------------------------------------------------------
-- Dormitory beds (migration 064)
-- ---------------------------------------------------------------------------
-- dbo.rooms.beds (040) is descriptive JSON on purpose — "nothing queries a
-- bed" was true until now. A dormitory room sells its beds individually, so
-- unlike an ordinary multi-bed room, something does query a bed: booking,
-- pricing and the overlap check all need a bed as a real row, not a count.
-- This graduates dormitory beds only, for rooms opted into it — an ordinary
-- room's beds JSON is untouched and this table stays empty for it.
IF COL_LENGTH('dbo.rooms', 'is_dormitory') IS NULL
    EXEC('ALTER TABLE dbo.rooms ADD is_dormitory BIT NOT NULL CONSTRAINT df_rooms_is_dormitory DEFAULT 0');

-- One row per physical bed. price_override is this bed's own nightly rate (a
-- window bunk costs more than an aisle one); NULL falls back to the room's
-- category base_price, the same fallback base_price_override already uses on
-- a booking.
IF OBJECT_ID('dbo.dormitory_beds', 'U') IS NULL
CREATE TABLE dbo.dormitory_beds (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    room_id        BIGINT NOT NULL REFERENCES dbo.rooms(id),
    bed_label      NVARCHAR(20) NOT NULL,
    price_override DECIMAL(10,2) NULL
        CONSTRAINT ck_dormitory_beds_price CHECK (price_override IS NULL OR price_override > 0),
    is_active      BIT NOT NULL DEFAULT 1,
    created_at     DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_dormitory_beds_room_label UNIQUE (room_id, bed_label)
);

-- Which bed a booking holds, when it holds one bed rather than the whole
-- room. NULL means a whole-room booking — unchanged for every non-dormitory
-- room, and on a dormitory room deliberately how a buyout is represented
-- (not a separate flag), since a buyout is otherwise exactly the whole-room
-- booking this table already knew how to hold.
IF COL_LENGTH('dbo.bookings', 'bed_id') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD bed_id BIGINT NULL REFERENCES dbo.dormitory_beds(id)');

-- Mirrors ix_bookings_room_dates but keyed on the bed, so a bed-level
-- overlap check seeks instead of scanning every booking on the room.
-- Filtered so ordinary-room bookings never touch it.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_bookings_bed_dates' AND object_id = OBJECT_ID('dbo.bookings'))
    CREATE INDEX ix_bookings_bed_dates ON dbo.bookings(bed_id, check_in_date, check_out_date)
        WHERE bed_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- Multiple dormitory beds in one booking (migration 089)
-- ---------------------------------------------------------------------------
-- A booking that holds two or more beds gets one row here per bed (bed_id
-- above also mirrors the first of them, kept in sync, so every existing
-- reader that only ever looked at bookings.bed_id still sees a real bed and
-- keeps working unchanged). A booking that holds only one bed, or the whole
-- room, or isn't a dormitory booking at all, gets no rows here at all.
IF OBJECT_ID('dbo.booking_beds', 'U') IS NULL
CREATE TABLE dbo.booking_beds (
    id          BIGINT IDENTITY(1,1) PRIMARY KEY,
    booking_id  BIGINT NOT NULL REFERENCES dbo.bookings(id),
    bed_id      BIGINT NOT NULL REFERENCES dbo.dormitory_beds(id),
    CONSTRAINT uq_booking_beds_booking_bed UNIQUE (booking_id, bed_id)
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_booking_beds_booking' AND object_id = OBJECT_ID('dbo.booking_beds'))
    CREATE INDEX ix_booking_beds_booking ON dbo.booking_beds(booking_id);

-- ---------------------------------------------------------------------------
-- Multiple rooms in one booking (migration 104)
-- ---------------------------------------------------------------------------
-- One row per room of a booking, each with its own dates, price, extras and
-- check-in/out. bookings.room_id keeps mirroring the first (primary) room, so
-- readers that only know it keep working; bookings.check_in_date /
-- check_out_date / total_price / status are the roll-up of these rows.
IF OBJECT_ID('dbo.booking_rooms', 'U') IS NULL
CREATE TABLE dbo.booking_rooms (
    id                    BIGINT IDENTITY(1,1) PRIMARY KEY,
    booking_id            BIGINT NOT NULL REFERENCES dbo.bookings(id),
    room_id               BIGINT NOT NULL REFERENCES dbo.rooms(id),
    check_in_date         DATE NOT NULL,
    check_out_date        DATE NOT NULL,
    status                NVARCHAR(20) NOT NULL
        CONSTRAINT df_booking_rooms_status DEFAULT 'BOOKED'
        CONSTRAINT ck_booking_rooms_status CHECK (status IN ('BOOKED','CHECKED_IN','CHECKED_OUT','CANCELLED')),
    actual_check_in_at    DATETIMEOFFSET NULL,
    actual_check_out_at   DATETIMEOFFSET NULL,
    base_price_override   DECIMAL(10,2) NULL,
    total_price           DECIMAL(10,2) NOT NULL CONSTRAINT df_booking_rooms_total DEFAULT 0,
    nightly_breakdown     NVARCHAR(MAX) NULL
        CONSTRAINT ck_booking_rooms_breakdown CHECK (nightly_breakdown IS NULL OR ISJSON(nightly_breakdown) = 1),
    late_checkout_charge  DECIMAL(10,2) NULL,
    late_checkout_minutes INT NULL,
    food_pin              NVARCHAR(6) NULL,
    CONSTRAINT uq_booking_rooms_booking_room UNIQUE (booking_id, room_id),
    CONSTRAINT ck_booking_rooms_dates CHECK (check_out_date > check_in_date)
);

-- Payment taken when one room leaves while others stay (migration 158).
IF OBJECT_ID('dbo.room_settlements', 'U') IS NULL
CREATE TABLE dbo.room_settlements (
    id               BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id         BIGINT NOT NULL REFERENCES dbo.lodges(id),
    booking_id       BIGINT NOT NULL REFERENCES dbo.bookings(id),
    booking_room_id  BIGINT NOT NULL REFERENCES dbo.booking_rooms(id),
    room_total       DECIMAL(10,2) NOT NULL,
    advance_applied  DECIMAL(10,2) NOT NULL DEFAULT 0,
    collected        DECIMAL(10,2) NOT NULL DEFAULT 0,
    late_charge      DECIMAL(10,2) NOT NULL DEFAULT 0,
    invoice_id       BIGINT NULL REFERENCES dbo.invoices(id),
    created_by       BIGINT NULL REFERENCES dbo.users(id),
    created_at       DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_room_settlements_room UNIQUE (booking_room_id)
);

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'fk_payment_lines_room_settlement')
ALTER TABLE dbo.payment_lines ADD CONSTRAINT fk_payment_lines_room_settlement
    FOREIGN KEY (room_settlement_id) REFERENCES dbo.room_settlements(id);


-- This room's share of the booking's concession (migration 105); total_price
-- above is already net of it.
IF COL_LENGTH('dbo.booking_rooms', 'discount_amount') IS NULL
    EXEC('ALTER TABLE dbo.booking_rooms ADD discount_amount DECIMAL(10,2) NOT NULL
          CONSTRAINT df_booking_rooms_discount DEFAULT 0');

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_booking_rooms_room_dates' AND object_id = OBJECT_ID('dbo.booking_rooms'))
    CREATE INDEX ix_booking_rooms_room_dates ON dbo.booking_rooms(room_id, check_in_date, check_out_date);

IF OBJECT_ID('dbo.booking_room_switchable_charges', 'U') IS NULL
CREATE TABLE dbo.booking_room_switchable_charges (
    booking_room_id BIGINT NOT NULL REFERENCES dbo.booking_rooms(id),
    charge_id       BIGINT NOT NULL REFERENCES dbo.switchable_charges(id),
    quantity        INT NOT NULL CONSTRAINT df_brsc_quantity DEFAULT 1
        CONSTRAINT ck_brsc_quantity CHECK (quantity >= 1),
    agreed_amount   DECIMAL(10,2) NULL
        CONSTRAINT ck_brsc_agreed CHECK (agreed_amount IS NULL OR agreed_amount >= 0),
    CONSTRAINT pk_booking_room_switchable_charges PRIMARY KEY (booking_room_id, charge_id)
);

-- ---------------------------------------------------------------------------
-- Dormitory room price and gender (migration 065)
-- ---------------------------------------------------------------------------
-- Price moves from the bed to the room: one rate for the whole dormitory,
-- same as every other room type, not a per-bed price. dormitory_beds keeps
-- no price column at all — nothing past this point reads or writes one.
IF COL_LENGTH('dbo.rooms', 'dormitory_price') IS NULL
    EXEC('ALTER TABLE dbo.rooms ADD dormitory_price DECIMAL(10,2) NULL
          CONSTRAINT ck_rooms_dormitory_price CHECK (dormitory_price IS NULL OR dormitory_price > 0)');

-- rate_snapshot — the room's base nightly rate when it was booked, so editing a
-- category's base_price only reaches bookings made afterwards. Pricing reads
-- base_price_override, then this, then the live category/dormitory price.
-- Backfill (first run only): live rate for stays not yet closed.
IF COL_LENGTH('dbo.booking_rooms', 'rate_snapshot') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.booking_rooms ADD rate_snapshot DECIMAL(10,2) NULL');
    EXEC('UPDATE br SET br.rate_snapshot = COALESCE(r.dormitory_price, c.base_price)
          FROM dbo.booking_rooms br
          JOIN dbo.rooms r ON r.id = br.room_id
          JOIN dbo.room_categories c ON c.id = r.category_id
          WHERE br.status IN (''BOOKED'', ''CHECKED_IN'')');
END

-- Which guests this dormitory room is for. NULL on every non-dormitory
-- room, and required in practice for a dormitory room by the application
-- layer, not by a NOT NULL here — a room mid-setup still has to save.
IF COL_LENGTH('dbo.rooms', 'dormitory_gender') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.rooms ADD dormitory_gender NVARCHAR(10) NULL');
    EXEC('ALTER TABLE dbo.rooms ADD CONSTRAINT ck_rooms_dormitory_gender
          CHECK (dormitory_gender IS NULL OR dormitory_gender IN (''MALE'', ''FEMALE'', ''BOTH''))');
END

IF COL_LENGTH('dbo.dormitory_beds', 'price_override') IS NOT NULL
BEGIN
    IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_dormitory_beds_price')
        EXEC('ALTER TABLE dbo.dormitory_beds DROP CONSTRAINT ck_dormitory_beds_price');
    EXEC('ALTER TABLE dbo.dormitory_beds DROP COLUMN price_override');
END

-- ---------------------------------------------------------------------------
-- Dormitory AC / Non-AC (migration 066)
-- ---------------------------------------------------------------------------
-- In place of a free extras checklist: a dormitory only ever needed to say
-- whether it has AC, so this is a plain tag, the same shape dormitory_gender
-- already is — descriptive, not a separate charge, already priced into
-- dormitory_price. Any room_switchable_charges rows a dormitory picked up
-- under 065 were cleared by that migration; nothing reads them for a
-- dormitory room from here on.
--
-- A string enum rather than a BIT: the app layer validates against
-- z.coerce.boolean(), which reads the string 'false' as true — any
-- non-empty string is truthy in JS — so a BIT here would have silently
-- turned every "Non-AC" pick into "AC" the first time a form posted it.
IF COL_LENGTH('dbo.rooms', 'dormitory_is_ac') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.rooms ADD dormitory_is_ac NVARCHAR(10) NULL');
    EXEC('ALTER TABLE dbo.rooms ADD CONSTRAINT ck_rooms_dormitory_is_ac
          CHECK (dormitory_is_ac IS NULL OR dormitory_is_ac IN (''AC'', ''NON_AC''))');
END

-- ---------------------------------------------------------------------------
-- Assets & Maintenance (migrations 067-070)
-- ---------------------------------------------------------------------------
-- Equipment a property owns — AC units, lifts, beds, geysers, generators —
-- tracked through registration, warranty/AMC, and repair. Deliberately a
-- separate domain from the kitchen's raw_materials inventory above: that
-- tracks consumable stock a dish eats, this tracks durable equipment a
-- technician fixes. Different lifecycle, different questions, so a shared
-- table would have to grow columns neither side uses.
--
-- A real table rather than a fixed enum, same reasoning as room_categories:
-- an owner adds hotel-specific categories (a resort's pool pump, a dormitory's
-- bunk frames) without a migration.
IF OBJECT_ID('dbo.asset_categories', 'U') IS NULL
CREATE TABLE dbo.asset_categories (
    id                          BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id                    BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name                        NVARCHAR(60) NOT NULL,
    -- WDV depreciation — set once per category, every asset filed under it
    -- shares the rate. See migration 093 and depreciation.js.
    depreciation_block          NVARCHAR(40) NULL,
    depreciation_rate_percent   DECIMAL(5,2) NULL
        CONSTRAINT ck_asset_categories_depreciation_rate CHECK (depreciation_rate_percent IS NULL OR (depreciation_rate_percent >= 0 AND depreciation_rate_percent <= 100)),
    -- 'WDV' declining balance (default) or 'SLM' straight-line — migration 103.
    depreciation_method         NVARCHAR(3) NOT NULL CONSTRAINT df_asset_categories_depreciation_method DEFAULT 'WDV'
        CONSTRAINT ck_asset_categories_depreciation_method CHECK (depreciation_method IN ('WDV', 'SLM')),
    is_active                   BIT NOT NULL DEFAULT 1,
    created_at                  DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_asset_categories_lodge_name UNIQUE (lodge_id, name)
);

-- The people and firms who service assets — AC contractors, lift AMC vendors,
-- electricians. Scoped to this module only; a shared procurement vendor
-- directory is a separate decision this table deliberately doesn't make.
IF OBJECT_ID('dbo.vendors', 'U') IS NULL
CREATE TABLE dbo.vendors (
    id              BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id        BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name            NVARCHAR(120) NOT NULL,
    contact_person  NVARCHAR(80) NULL,
    phone           NVARCHAR(20) NULL,
    -- A second number — the shop's owner and staff often carry different
    -- phones. Optional, same shape as phone. Added in 088_vendors_alt_phone.sql.
    alt_phone       NVARCHAR(20) NULL,
    email           NVARCHAR(120) NULL,
    specialty       NVARCHAR(80) NULL,
    notes           NVARCHAR(400) NULL,
    is_active       BIT NOT NULL DEFAULT 1,
    created_at      DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    -- Which tab this vendor belongs to: 'asset', 'expense', or 'income'.
    -- Added in 098_vendors_kind.sql once the same shared row was found
    -- leaking across Assets/Expenses/Income — each module now gets its own
    -- slice of this table instead of one lodge-wide free-for-all list.
    kind            NVARCHAR(20) NOT NULL DEFAULT 'expense',
    CONSTRAINT uq_vendors_lodge_kind_name UNIQUE (lodge_id, kind, name)
);

-- One running asset-tag sequence per lodge. Allocated with an atomic
-- UPDATE ... OUTPUT in assets.service.js — never SELECT MAX()+1. A single
-- lodge-wide series rather than one per category: a hotel with a handful of
-- assets a month has no use for "AC-0001, AC-0002" resetting a counter per
-- category when "AST-0001, AST-0002" already tells everything on one shelf
-- apart.
IF OBJECT_ID('dbo.asset_tag_counters', 'U') IS NULL
CREATE TABLE dbo.asset_tag_counters (
    lodge_id     BIGINT NOT NULL PRIMARY KEY REFERENCES dbo.lodges(id),
    next_number  INT NOT NULL DEFAULT 1
);

-- One physical piece of equipment. Location is room_id where the asset lives
-- in a room, plus free-text floor/department for anything that doesn't —
-- lobby AC, the lift, a generator. Mirrors dbo.rooms.floor, which is already
-- free text with no backing table: a normalised location hierarchy would be
-- solving a problem hotel-scale asset counts don't have.
--
-- qr_token is a GUID, not the numeric id, so a printed/scanned QR code never
-- exposes a sequential internal id.
--
-- asset_tag is system-generated (AST-0001, AST-0002…) rather than typed, so
-- it can be relied on as a real identifier — a free-text field would let two
-- assets collide on the same sticker, or one owner's "AC1" mean nothing to
-- the next. Unique per lodge, not globally: two lodges independently reach
-- "AST-0001" and that's fine, they never appear on the same screen.
IF OBJECT_ID('dbo.assets', 'U') IS NULL
CREATE TABLE dbo.assets (
    id                 BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id           BIGINT NOT NULL REFERENCES dbo.lodges(id),
    category_id        BIGINT NOT NULL REFERENCES dbo.asset_categories(id),
    name               NVARCHAR(120) NOT NULL,
    asset_tag          NVARCHAR(40) NOT NULL,
    brand              NVARCHAR(80) NULL,
    model              NVARCHAR(80) NULL,
    serial_number      NVARCHAR(120) NULL,
    purchase_date      DATE NULL,
    purchase_cost      DECIMAL(12,2) NULL
        CONSTRAINT ck_assets_purchase_cost CHECK (purchase_cost IS NULL OR purchase_cost >= 0),
    -- Expected useful life, entered once at registration — drives the
    -- straight-line depreciation estimate shown on the registration form.
    -- Never used by the P/L report, which depreciates by the category's WDV
    -- rate instead (see migration 093).
    useful_life_years  TINYINT NULL
        CONSTRAINT ck_assets_useful_life_years CHECK (useful_life_years IS NULL OR useful_life_years >= 0),
    useful_life_months TINYINT NULL
        CONSTRAINT ck_assets_useful_life_months CHECK (useful_life_months IS NULL OR (useful_life_months >= 0 AND useful_life_months <= 11)),
    room_id            BIGINT NULL REFERENCES dbo.rooms(id),
    floor              NVARCHAR(20) NULL,
    department         NVARCHAR(60) NULL,
    location_note      NVARCHAR(200) NULL,
    vendor_id          BIGINT NULL REFERENCES dbo.vendors(id),
    warranty_expiry    DATE NULL,
    amc_expiry         DATE NULL,
    amc_coverage_note  NVARCHAR(200) NULL,
    -- The uploaded purchase bill's generated filename, never the original
    -- name or a path — same shape as dbo.bookings.id_proof_document. Served
    -- through GET /assets/:id/bill rather than a public URL.
    bill_document      NVARCHAR(255) NULL,
    status             NVARCHAR(20) NOT NULL DEFAULT 'IN_USE'
        CONSTRAINT ck_assets_status CHECK (status IN ('IN_USE', 'UNDER_REPAIR', 'RETIRED')),
    -- Dead stock register fields — only ever set when status = RETIRED.
    dead_date          DATE NULL,
    dead_reason        NVARCHAR(200) NULL,
    disposal_note      NVARCHAR(300) NULL,
    recovery_cost      DECIMAL(12,2) NULL
        CONSTRAINT ck_assets_recovery_cost CHECK (recovery_cost IS NULL OR recovery_cost >= 0),
    disposed_by        NVARCHAR(80) NULL,
    qr_token           UNIQUEIDENTIFIER NOT NULL DEFAULT NEWID(),
    is_active          BIT NOT NULL DEFAULT 1,
    created_at         DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    updated_at         DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_assets_qr_token UNIQUE (qr_token),
    CONSTRAINT uq_assets_lodge_tag UNIQUE (lodge_id, asset_tag)
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_assets_lodge' AND object_id = OBJECT_ID('dbo.assets'))
CREATE INDEX ix_assets_lodge ON dbo.assets(lodge_id, is_active);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_assets_room' AND object_id = OBJECT_ID('dbo.assets'))
CREATE INDEX ix_assets_room ON dbo.assets(room_id) WHERE room_id IS NOT NULL;

-- The coverage an asset has had over its life: the maker's warranty first,
-- then an AMC, then that AMC renewed — one row per period rather than two
-- flat dates on the asset, because "who covered it when it broke last year"
-- is a real question once an AMC has renewed a few times and the old vendor
-- and terms would otherwise be gone the moment the new period is entered.
--
-- assets.warranty_expiry / amc_expiry stay as they are — a cache of this
-- table's latest END_DATE per type, kept for the cheap "expiring soon" badge
-- the register list already computes from them. This table is the record;
-- those two columns are a read-shortcut over it, rewritten by
-- assets.service.js whenever a period is added here.
IF OBJECT_ID('dbo.asset_coverage_periods', 'U') IS NULL
CREATE TABLE dbo.asset_coverage_periods (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    asset_id       BIGINT NOT NULL REFERENCES dbo.assets(id),
    coverage_type  NVARCHAR(10) NOT NULL
        CONSTRAINT ck_coverage_type CHECK (coverage_type IN ('WARRANTY', 'AMC')),
    vendor_id      BIGINT NULL REFERENCES dbo.vendors(id),
    start_date     DATE NULL,
    end_date       DATE NOT NULL,
    cost           DECIMAL(12,2) NULL
        CONSTRAINT ck_coverage_cost CHECK (cost IS NULL OR cost >= 0),
    coverage_note  NVARCHAR(200) NULL,
    created_at     DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_coverage_asset' AND object_id = OBJECT_ID('dbo.asset_coverage_periods'))
CREATE INDEX ix_coverage_asset ON dbo.asset_coverage_periods(asset_id, coverage_type, end_date DESC);

-- A breakdown report and a maintenance record in one: it opens as the issue
-- filed against an asset, and closing it is the completed service. There is
-- no separate service-history table — an asset's history is just its work
-- orders, oldest to newest.
IF OBJECT_ID('dbo.asset_work_orders', 'U') IS NULL
CREATE TABLE dbo.asset_work_orders (
    id                 BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id           BIGINT NOT NULL REFERENCES dbo.lodges(id),
    asset_id           BIGINT NOT NULL REFERENCES dbo.assets(id),
    issue_type         NVARCHAR(20) NOT NULL DEFAULT 'BREAKDOWN'
        CONSTRAINT ck_wo_issue_type CHECK (issue_type IN ('BREAKDOWN', 'ROUTINE_SERVICE')),
    description        NVARCHAR(400) NOT NULL,
    status             NVARCHAR(20) NOT NULL DEFAULT 'OPEN'
        CONSTRAINT ck_wo_status CHECK (status IN ('OPEN', 'IN_PROGRESS', 'CLOSED')),
    reported_by        BIGINT NULL REFERENCES dbo.users(id),
    assigned_to_name   NVARCHAR(80) NULL,
    vendor_id          BIGINT NULL REFERENCES dbo.vendors(id),
    parts_cost         DECIMAL(12,2) NULL
        CONSTRAINT ck_wo_parts_cost CHECK (parts_cost IS NULL OR parts_cost >= 0),
    labor_cost         DECIMAL(12,2) NULL
        CONSTRAINT ck_wo_labor_cost CHECK (labor_cost IS NULL OR labor_cost >= 0),
    parts_used_note    NVARCHAR(400) NULL,
    is_warranty_claim  BIT NOT NULL DEFAULT 0,
    resolution_note    NVARCHAR(400) NULL,
    opened_at          DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    closed_at          DATETIMEOFFSET NULL,
    created_at         DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    updated_at         DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_wo_lodge' AND object_id = OBJECT_ID('dbo.asset_work_orders'))
CREATE INDEX ix_wo_lodge ON dbo.asset_work_orders(lodge_id, status);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_wo_asset' AND object_id = OBJECT_ID('dbo.asset_work_orders'))
CREATE INDEX ix_wo_asset ON dbo.asset_work_orders(asset_id, id DESC);

-- assets.manage on the OWNER built-in role. Only where it is still at its
-- shipped default; a customised built-in keeps its own set — the owner grants
-- the section from Staff & roles there. Same pattern as events.manage above
-- (migration 047).
IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'OWNER'
           AND permissions = '["rooms.manage","bookings.manage","billing.manage","guests.view","reports.view","staff.manage","food.manage","orders.manage","events.manage"]')
UPDATE dbo.roles
SET permissions = '["rooms.manage","bookings.manage","billing.manage","guests.view","reports.view","staff.manage","food.manage","orders.manage","events.manage","assets.manage"]'
WHERE lodge_id IS NULL AND role_key = 'OWNER';

-- ---------------------------------------------------------------------------
-- Expense Management module (migrations 076-077)
-- ---------------------------------------------------------------------------
--
-- dbo.vendors above is now a shared payee directory used by both Assets and
-- Expenses — no schema change needed for that, just no longer Assets-owned.

-- A real table rather than a fixed enum, same reasoning as asset_categories.
-- Left empty by default — a category exists once it's typed or picked from a
-- suggestion list in the expense form and used to save an expense.
IF OBJECT_ID('dbo.expense_categories', 'U') IS NULL
CREATE TABLE dbo.expense_categories (
    id          BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id    BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name        NVARCHAR(80) NOT NULL,
    -- The multi-year P&L's Interest/Tax rows — an owner tags a category
    -- once ("Bank Loan EMI" -> is_interest) and every expense filed under
    -- it rolls into that row. Mutually exclusive by convention, never both.
    -- See migration 097.
    is_interest BIT NOT NULL DEFAULT 0,
    is_tax      BIT NOT NULL DEFAULT 0,
    is_active   BIT NOT NULL DEFAULT 1,
    created_at  DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_expense_categories_lodge_name UNIQUE (lodge_id, name)
);

-- A repeat schedule — rent, electricity, a monthly AMC — not a fixed cost:
-- amount/vendor aren't set here, only entered per occurrence when the desk
-- logs it (logRecurringOccurrence in expenses.service.js). next_due_date is
-- a reminder only; nothing generates automatically from it.
IF OBJECT_ID('dbo.expense_recurring_templates', 'U') IS NULL
CREATE TABLE dbo.expense_recurring_templates (
    id                  BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id            BIGINT NOT NULL REFERENCES dbo.lodges(id),
    category_id         BIGINT NOT NULL REFERENCES dbo.expense_categories(id),
    vendor_id           BIGINT NULL REFERENCES dbo.vendors(id),
    title               NVARCHAR(120) NOT NULL,
    amount              DECIMAL(12,2) NULL,
    frequency           NVARCHAR(20) NOT NULL
        CONSTRAINT ck_expense_templates_frequency CHECK (frequency IN ('MONTHLY', 'QUARTERLY', 'YEARLY')),
    next_due_date       DATE NOT NULL,
    is_active           BIT NOT NULL DEFAULT 1,
    created_at          DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_expense_templates_lodge' AND object_id = OBJECT_ID('dbo.expense_recurring_templates'))
CREATE INDEX ix_expense_templates_lodge ON dbo.expense_recurring_templates(lodge_id, is_active, next_due_date);

-- The actual ledger of what the property spent. payment_method started as
-- payment_lines' CASH/UPI/CARD vocabulary but expenses needed a wider one —
-- a vendor bill is as often settled by cheque or bank transfer as by any of
-- those three (migration 081).
IF OBJECT_ID('dbo.expenses', 'U') IS NULL
CREATE TABLE dbo.expenses (
    id                      BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id                BIGINT NOT NULL REFERENCES dbo.lodges(id),
    category_id             BIGINT NOT NULL REFERENCES dbo.expense_categories(id),
    vendor_id               BIGINT NULL REFERENCES dbo.vendors(id),
    recurring_template_id   BIGINT NULL REFERENCES dbo.expense_recurring_templates(id),
    title                   NVARCHAR(120) NOT NULL,
    description             NVARCHAR(400) NULL,
    amount                  DECIMAL(12,2) NOT NULL
        CONSTRAINT ck_expenses_amount CHECK (amount >= 0),
    payment_method          NVARCHAR(20) NOT NULL
        CONSTRAINT ck_expenses_payment_method
        CHECK (payment_method IN ('CASH', 'UPI', 'CARD', 'CHEQUE', 'BANK_TRANSFER', 'WALLET', 'OTHER')),
    -- Whether this bill is actually settled yet — a vendor invoice can sit
    -- partially paid or fully pending. amount_paid only means anything for
    -- PARTIAL; PAID defaults it to the full amount, PENDING to 0.
    payment_status          NVARCHAR(10) NOT NULL DEFAULT 'PAID'
        CONSTRAINT ck_expenses_payment_status CHECK (payment_status IN ('PAID', 'PARTIAL', 'PENDING')),
    amount_paid             DECIMAL(12,2) NULL,
    expense_date            DATE NOT NULL,
    -- Stores the uploaded receipt's filename (a UUID the upload middleware
    -- generated), never the original filename or a path — same reasoning as
    -- dbo.assets.bill_document. Access goes through the authenticated
    -- GET /expenses/:id/bill route.
    bill_document           NVARCHAR(255) NULL,
    created_by              BIGINT NULL REFERENCES dbo.users(id),
    -- Set only when this row was generated automatically from an asset
    -- purchase, a work order close, or a coverage/AMC renewal — see
    -- migration 078. NULL for anything typed by hand in the Expenses tab.
    asset_id                BIGINT NULL REFERENCES dbo.assets(id),
    -- laundry_order_id/linen_movement_id (same "origin marker" pattern as
    -- asset_id, for what an outside laundry was paid) are added further down
    -- this file via ALTER TABLE, not inline here — dbo.laundry_orders and
    -- dbo.linen_movements are both created later in this script, so an
    -- inline REFERENCES to either would fail on a fresh database. See the
    -- comment by service_usages.laundry_order_id for the same deferral.
    created_at              DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    updated_at              DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_expenses_lodge' AND object_id = OBJECT_ID('dbo.expenses'))
CREATE INDEX ix_expenses_lodge ON dbo.expenses(lodge_id, expense_date DESC);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_expenses_category' AND object_id = OBJECT_ID('dbo.expenses'))
CREATE INDEX ix_expenses_category ON dbo.expenses(category_id);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_expenses_asset' AND object_id = OBJECT_ID('dbo.expenses'))
CREATE INDEX ix_expenses_asset ON dbo.expenses(asset_id) WHERE asset_id IS NOT NULL;

-- One expense can be settled in several payments — part cash today, the
-- rest by UPI next week. expenses.amount_paid is a running total kept in
-- sync by the service layer as these rows are added or removed;
-- payment_status is derived from it, not stored as its own choice.
IF OBJECT_ID('dbo.expense_payments', 'U') IS NULL
CREATE TABLE dbo.expense_payments (
    id              BIGINT IDENTITY(1,1) PRIMARY KEY,
    expense_id      BIGINT NOT NULL REFERENCES dbo.expenses(id) ON DELETE CASCADE,
    amount          DECIMAL(12,2) NOT NULL
        CONSTRAINT ck_expense_payments_amount CHECK (amount > 0),
    payment_method  NVARCHAR(20) NOT NULL
        CONSTRAINT ck_expense_payments_method
        CHECK (payment_method IN ('CASH', 'UPI', 'CARD', 'CHEQUE', 'BANK_TRANSFER', 'WALLET', 'OTHER')),
    -- Cheque number, UTR, transaction id, … — which one depends on
    -- payment_method; this column just stores whatever the frontend asked
    -- for under that method's own label. Optional throughout.
    reference_number NVARCHAR(80) NULL,
    paid_date       DATE NOT NULL,
    created_at      DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_expense_payments_expense' AND object_id = OBJECT_ID('dbo.expense_payments'))
CREATE INDEX ix_expense_payments_expense ON dbo.expense_payments(expense_id);

-- Other Income module — full mirror of Expenses above, reversed: money
-- coming in that isn't room/food/function billing. See migration 095.
IF OBJECT_ID('dbo.income_categories', 'U') IS NULL
CREATE TABLE dbo.income_categories (
    id          BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id    BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name        NVARCHAR(80) NOT NULL,
    is_active   BIT NOT NULL DEFAULT 1,
    created_at  DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_income_categories_lodge_name UNIQUE (lodge_id, name)
);

IF OBJECT_ID('dbo.income_recurring_templates', 'U') IS NULL
CREATE TABLE dbo.income_recurring_templates (
    id                  BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id            BIGINT NOT NULL REFERENCES dbo.lodges(id),
    category_id         BIGINT NOT NULL REFERENCES dbo.income_categories(id),
    payer_id            BIGINT NULL REFERENCES dbo.vendors(id),
    title               NVARCHAR(120) NOT NULL,
    frequency           NVARCHAR(20) NOT NULL,
    next_due_date       DATE NOT NULL,
    is_active           BIT NOT NULL DEFAULT 1,
    created_at          DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT ck_income_templates_frequency CHECK (frequency IN ('MONTHLY', 'QUARTERLY', 'YEARLY'))
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_income_templates_lodge' AND object_id = OBJECT_ID('dbo.income_recurring_templates'))
CREATE INDEX ix_income_templates_lodge ON dbo.income_recurring_templates(lodge_id, is_active, next_due_date);

IF OBJECT_ID('dbo.income_entries', 'U') IS NULL
CREATE TABLE dbo.income_entries (
    id                      BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id                BIGINT NOT NULL REFERENCES dbo.lodges(id),
    category_id             BIGINT NOT NULL REFERENCES dbo.income_categories(id),
    payer_id                BIGINT NULL REFERENCES dbo.vendors(id),
    recurring_template_id   BIGINT NULL REFERENCES dbo.income_recurring_templates(id),
    title                   NVARCHAR(120) NOT NULL,
    description             NVARCHAR(400) NULL,
    amount                  DECIMAL(12,2) NOT NULL,
    payment_method          NVARCHAR(20) NOT NULL,
    payment_status          NVARCHAR(10) NOT NULL
        CONSTRAINT df_income_entries_payment_status DEFAULT 'PAID'
        CONSTRAINT ck_income_entries_payment_status CHECK (payment_status IN ('PAID', 'PARTIAL', 'PENDING')),
    amount_received         DECIMAL(12,2) NULL,
    income_date             DATE NOT NULL,
    receipt_document        NVARCHAR(255) NULL,
    created_by              BIGINT NULL REFERENCES dbo.users(id),
    created_at              DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    updated_at              DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT ck_income_entries_payment_method CHECK (payment_method IN ('CASH', 'UPI', 'CARD', 'CHEQUE', 'BANK_TRANSFER', 'WALLET', 'OTHER')),
    CONSTRAINT ck_income_entries_amount CHECK (amount >= 0)
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_income_entries_lodge' AND object_id = OBJECT_ID('dbo.income_entries'))
CREATE INDEX ix_income_entries_lodge ON dbo.income_entries(lodge_id, income_date DESC);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_income_entries_category' AND object_id = OBJECT_ID('dbo.income_entries'))
CREATE INDEX ix_income_entries_category ON dbo.income_entries(category_id);

IF OBJECT_ID('dbo.income_receipts', 'U') IS NULL
CREATE TABLE dbo.income_receipts (
    id              BIGINT IDENTITY(1,1) PRIMARY KEY,
    income_id       BIGINT NOT NULL REFERENCES dbo.income_entries(id) ON DELETE CASCADE,
    amount          DECIMAL(12,2) NOT NULL
        CONSTRAINT ck_income_receipts_amount CHECK (amount > 0),
    payment_method  NVARCHAR(20) NOT NULL
        CONSTRAINT ck_income_receipts_method
        CHECK (payment_method IN ('CASH', 'UPI', 'CARD', 'CHEQUE', 'BANK_TRANSFER', 'WALLET', 'OTHER')),
    reference_number NVARCHAR(80) NULL,
    received_date   DATE NOT NULL,
    created_at      DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_income_receipts_income' AND object_id = OBJECT_ID('dbo.income_receipts'))
CREATE INDEX ix_income_receipts_income ON dbo.income_receipts(income_id);

-- expenses.manage on the OWNER built-in role. Only where it is still at its
-- shipped default (now including assets.manage from migration 071); a
-- customised built-in keeps its own set. Same pattern as assets.manage above.
IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'OWNER'
           AND permissions = '["rooms.manage","bookings.manage","billing.manage","guests.view","reports.view","staff.manage","food.manage","orders.manage","events.manage","assets.manage"]')
UPDATE dbo.roles
SET permissions = '["rooms.manage","bookings.manage","billing.manage","guests.view","reports.view","staff.manage","food.manage","orders.manage","events.manage","assets.manage","expenses.manage"]'
WHERE lodge_id IS NULL AND role_key = 'OWNER';

-- orders.take (migration 083): splits "food orders" into kitchen work
-- (orders.manage — the queue) and captain work (orders.take — placing a new
-- order from a table or room). OWNER and RECEPTION keep placing orders too,
-- so both pick up orders.take alongside orders.manage; KITCHEN is unchanged.
-- Only where still at shipped defaults; a customised built-in keeps its own set.
IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'OWNER'
           AND permissions = '["rooms.manage","bookings.manage","billing.manage","guests.view","reports.view","staff.manage","food.manage","orders.manage","events.manage","assets.manage","expenses.manage"]')
UPDATE dbo.roles
SET permissions = '["rooms.manage","bookings.manage","billing.manage","guests.view","reports.view","staff.manage","food.manage","orders.manage","orders.take","events.manage","assets.manage","expenses.manage"]'
WHERE lodge_id IS NULL AND role_key = 'OWNER';

IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'RECEPTION'
           AND permissions = '["bookings.manage","billing.manage","guests.view","orders.manage","events.manage"]')
UPDATE dbo.roles
SET permissions = '["bookings.manage","billing.manage","guests.view","orders.manage","orders.take","events.manage"]'
WHERE lodge_id IS NULL AND role_key = 'RECEPTION';

IF NOT EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'CAPTAIN')
INSERT INTO dbo.roles (lodge_id, role_key, name, description, is_system, permissions) VALUES
    (NULL, 'CAPTAIN', 'Captain', 'Takes orders from tables and rooms.', 1, '["orders.take"]');

-- Accountant (migration 084): billing + expenses under a job title. Events
-- Manager and Assets Manager were dropped again (migration 101).
IF NOT EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'ACCOUNTANT')
INSERT INTO dbo.roles (lodge_id, role_key, name, description, is_system, permissions) VALUES
    (NULL, 'ACCOUNTANT', 'Accountant', 'Billing, payments and property expenses.', 1,
     '["billing.manage","expenses.manage","events.manage"]');
-- events.manage rides along on the global default (migration 090) so a
-- property with the function diary switched on has its Accountant reconcile
-- event revenue too, the same as room and food revenue. No capability gate
-- needed here beyond events.manage's own: permissionsFor/validatePermissions
-- already drop it from what a rooms-only or restaurant-only lodge can see or
-- save, the same way it already hides from every other role.

-- orders.cook (migration 085): splits cooking (queued through delivered, and
-- item-ready ticks) out of orders.manage, which now covers view/accept/cancel
-- only. KITCHEN is the only role that picks it up — OWNER and RECEPTION keep
-- orders.manage as shipped and stay view-plus-accept-and-cancel on the queue.
IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'KITCHEN'
           AND permissions = '["orders.manage"]')
UPDATE dbo.roles
SET permissions = '["orders.manage","orders.cook"]'
WHERE lodge_id IS NULL AND role_key = 'KITCHEN';

-- income.manage on the OWNER and ACCOUNTANT built-in roles (migration 096).
IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'OWNER'
           AND permissions = '["rooms.manage","bookings.manage","billing.manage","guests.view","reports.view","staff.manage","food.manage","orders.manage","orders.take","events.manage","assets.manage","expenses.manage"]')
UPDATE dbo.roles
SET permissions = '["rooms.manage","bookings.manage","billing.manage","guests.view","reports.view","staff.manage","food.manage","orders.manage","orders.take","events.manage","assets.manage","expenses.manage","income.manage"]'
WHERE lodge_id IS NULL AND role_key = 'OWNER';

IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'ACCOUNTANT'
           AND permissions = '["billing.manage","expenses.manage","events.manage"]')
UPDATE dbo.roles
SET permissions = '["billing.manage","expenses.manage","events.manage","income.manage"]'
WHERE lodge_id IS NULL AND role_key = 'ACCOUNTANT';

-- profitLoss.view on the OWNER and ACCOUNTANT built-in roles (migration 100).
IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'OWNER'
           AND permissions = '["rooms.manage","bookings.manage","billing.manage","guests.view","reports.view","staff.manage","food.manage","orders.manage","orders.take","events.manage","assets.manage","expenses.manage","income.manage"]')
UPDATE dbo.roles
SET permissions = '["rooms.manage","bookings.manage","billing.manage","guests.view","reports.view","staff.manage","food.manage","orders.manage","orders.take","events.manage","assets.manage","expenses.manage","income.manage","profitLoss.view"]'
WHERE lodge_id IS NULL AND role_key = 'OWNER';

IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'ACCOUNTANT'
           AND permissions = '["billing.manage","expenses.manage","events.manage","income.manage"]')
UPDATE dbo.roles
SET permissions = '["billing.manage","expenses.manage","events.manage","income.manage","profitLoss.view"]'
WHERE lodge_id IS NULL AND role_key = 'ACCOUNTANT';
-- Role descriptions brought in line with how orders now flow. Only rows still
-- carrying the original wording are touched, so a description an owner has
-- edited is left alone. Permissions are not changed.
UPDATE dbo.roles SET description = 'Front desk — bookings, check-in/out, billing, the guest register and food orders.'
WHERE lodge_id IS NULL AND role_key = 'RECEPTION'
  AND description = 'Front desk — bookings, check-in/out, billing and the guest register.';

UPDATE dbo.roles SET description = 'Kitchen — sees the live queue, starts cooking and marks orders ready. Cannot take, cancel or deliver orders.'
WHERE lodge_id IS NULL AND role_key = 'KITCHEN' AND description = 'Food orders only.';

UPDATE dbo.roles SET description = 'Floor — takes orders, accepts guest QR orders, edits, cancels, returns and delivers dishes until billed.'
WHERE lodge_id IS NULL AND role_key = 'CAPTAIN' AND description = 'Takes orders from tables and rooms.';

UPDATE dbo.roles SET description = 'Billing, payments, expenses, income and profit & loss.'
WHERE lodge_id IS NULL AND role_key = 'ACCOUNTANT' AND description = 'Billing, payments and property expenses.';

-- Kitchen gets Menu & QR codes (migration 107).
IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'KITCHEN'
           AND permissions = '["orders.manage","orders.cook"]')
UPDATE dbo.roles
SET permissions = '["orders.manage","orders.cook","food.manage"]'
WHERE lodge_id IS NULL AND role_key = 'KITCHEN';

-- Captain's "ready to bill" mark (migration 108).
IF COL_LENGTH('dbo.food_orders', 'ready_to_bill_at') IS NULL
    EXEC('ALTER TABLE dbo.food_orders ADD ready_to_bill_at DATETIMEOFFSET NULL');

-- reports.view on the ACCOUNTANT built-in role (migration 105).
IF EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'ACCOUNTANT'
           AND permissions = '["billing.manage","expenses.manage","events.manage","income.manage","profitLoss.view"]')
UPDATE dbo.roles
SET permissions = '["billing.manage","expenses.manage","events.manage","income.manage","profitLoss.view","reports.view"]'
WHERE lodge_id IS NULL AND role_key = 'ACCOUNTANT';

-- Other services is a per-property add-on (migration 113).
IF COL_LENGTH('dbo.lodges', 'has_other_services') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD has_other_services BIT NOT NULL CONSTRAINT df_lodges_has_other_services DEFAULT 0');

-- Other services sold per use (migration 112).
IF OBJECT_ID('dbo.lodge_services', 'U') IS NULL
CREATE TABLE dbo.lodge_services (
    id               BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id         BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name             NVARCHAR(100) NOT NULL,
    unit_label       NVARCHAR(30) NOT NULL DEFAULT 'use',
    price            DECIMAL(10,2) NOT NULL CONSTRAINT ck_lodge_services_price CHECK (price >= 0),
    gst_rate_percent DECIMAL(5,2) NOT NULL DEFAULT 18,
    is_active        BIT NOT NULL DEFAULT 1,
    created_at       DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

IF OBJECT_ID('dbo.service_usages', 'U') IS NULL
CREATE TABLE dbo.service_usages (
    id                BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id          BIGINT NOT NULL REFERENCES dbo.lodges(id),
    service_id        BIGINT NULL REFERENCES dbo.lodge_services(id),
    service_name      NVARCHAR(100) NOT NULL,
    unit_label        NVARCHAR(30) NOT NULL,
    unit_price        DECIMAL(10,2) NOT NULL,
    gst_rate_percent  DECIMAL(5,2) NOT NULL,
    quantity          DECIMAL(8,2) NOT NULL CONSTRAINT ck_service_usages_qty CHECK (quantity > 0),
    line_total        DECIMAL(10,2) NOT NULL,
    room_id           BIGINT NULL REFERENCES dbo.rooms(id),
    booking_id        BIGINT NULL REFERENCES dbo.bookings(id),
    guest_name        NVARCHAR(200) NULL,
    guest_phone       NVARCHAR(20) NULL,
    note              NVARCHAR(300) NULL,
    status            NVARCHAR(12) NOT NULL DEFAULT 'IN_USE'
        CONSTRAINT ck_service_usages_status CHECK (status IN ('IN_USE', 'COMPLETED', 'CANCELLED')),
    on_room_bill      BIT NOT NULL CONSTRAINT df_service_usages_on_room_bill DEFAULT 0,
    invoice_id        BIGINT NULL REFERENCES dbo.invoices(id),
    voided_invoice_id BIGINT NULL REFERENCES dbo.invoices(id),
    started_at        DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    completed_at      DATETIMEOFFSET NULL,
    created_by        BIGINT NULL REFERENCES dbo.users(id)
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_service_usages_lodge' AND object_id = OBJECT_ID('dbo.service_usages'))
    EXEC('CREATE INDEX ix_service_usages_lodge ON dbo.service_usages(lodge_id, status, started_at)');

-- The token handed to the guest when a service is taken: 1, 2, 3 ... per
-- property per day. NULL on guest laundry and on uses from before tokens.
IF COL_LENGTH('dbo.service_usages', 'token_number') IS NULL
    EXEC('ALTER TABLE dbo.service_usages ADD token_number INT NULL, token_date DATE NULL');

IF OBJECT_ID('dbo.service_token_counters', 'U') IS NULL
CREATE TABLE dbo.service_token_counters (
    lodge_id     BIGINT NOT NULL REFERENCES dbo.lodges(id),
    token_date   DATE NOT NULL,
    next_number  INT NOT NULL DEFAULT 1,
    CONSTRAINT pk_service_token_counters PRIMARY KEY (lodge_id, token_date)
);

IF COL_LENGTH('dbo.invoices', 'service_subtotal') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD service_subtotal DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_service_subtotal DEFAULT 0');
IF COL_LENGTH('dbo.invoices', 'service_cgst_amount') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD service_cgst_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_service_cgst DEFAULT 0');
IF COL_LENGTH('dbo.invoices', 'service_sgst_amount') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD service_sgst_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_service_sgst DEFAULT 0');

-- Housekeeping add-on (migrations 114-116): room cleaning, hotel linen, guest laundry.
IF COL_LENGTH('dbo.lodges', 'has_housekeeping') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD has_housekeeping BIT NOT NULL CONSTRAINT df_lodges_has_housekeeping DEFAULT 0');

IF OBJECT_ID('dbo.housekeeping_rooms', 'U') IS NULL
CREATE TABLE dbo.housekeeping_rooms (
    room_id             BIGINT NOT NULL PRIMARY KEY REFERENCES dbo.rooms(id),
    lodge_id            BIGINT NOT NULL REFERENCES dbo.lodges(id),
    last_cleaned_at     DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    needs_cleaning      BIT NOT NULL DEFAULT 0,
    cleaning_started_at DATETIMEOFFSET NULL,
    cleaning_by         BIGINT NULL REFERENCES dbo.users(id),
    out_of_order        BIT NOT NULL DEFAULT 0,
    out_of_order_note   NVARCHAR(300) NULL
);

IF OBJECT_ID('dbo.housekeeping_log', 'U') IS NULL
CREATE TABLE dbo.housekeeping_log (
    id          BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id    BIGINT NOT NULL REFERENCES dbo.lodges(id),
    room_id     BIGINT NOT NULL REFERENCES dbo.rooms(id),
    cleaned_by  BIGINT NULL REFERENCES dbo.users(id),
    started_at  DATETIMEOFFSET NOT NULL,
    done_at     DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    issues      NVARCHAR(500) NULL,
    lost_found  NVARCHAR(500) NULL
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_housekeeping_log_lodge' AND object_id = OBJECT_ID('dbo.housekeeping_log'))
    EXEC('CREATE INDEX ix_housekeeping_log_lodge ON dbo.housekeeping_log(lodge_id, done_at)');

IF OBJECT_ID('dbo.linen_items', 'U') IS NULL
CREATE TABLE dbo.linen_items (
    id          BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id    BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name        NVARCHAR(80) NOT NULL,
    total_owned INT NOT NULL DEFAULT 0 CONSTRAINT ck_linen_items_owned CHECK (total_owned >= 0),
    is_active   BIT NOT NULL DEFAULT 1
);

IF OBJECT_ID('dbo.linen_movements', 'U') IS NULL
CREATE TABLE dbo.linen_movements (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    linen_item_id  BIGINT NOT NULL REFERENCES dbo.linen_items(id),
    kind           NVARCHAR(10) NOT NULL
        CONSTRAINT ck_linen_movements_kind CHECK (kind IN ('CHANGED', 'SENT', 'RECEIVED', 'LOST', 'DAMAGED')),
    source         NVARCHAR(10) NULL
        CONSTRAINT ck_linen_movements_source CHECK (source IS NULL OR source IN ('LAUNDRY', 'STORE')),
    quantity       INT NOT NULL CONSTRAINT ck_linen_movements_qty CHECK (quantity > 0),
    room_id        BIGINT NULL REFERENCES dbo.rooms(id),
    note           NVARCHAR(300) NULL,
    created_by     BIGINT NULL REFERENCES dbo.users(id),
    created_at     DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_linen_movements_item' AND object_id = OBJECT_ID('dbo.linen_movements'))
    EXEC('CREATE INDEX ix_linen_movements_item ON dbo.linen_movements(lodge_id, linen_item_id)');

IF OBJECT_ID('dbo.laundry_orders', 'U') IS NULL
CREATE TABLE dbo.laundry_orders (
    id            BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id      BIGINT NOT NULL REFERENCES dbo.lodges(id),
    tag_number    INT NOT NULL,
    room_id       BIGINT NULL REFERENCES dbo.rooms(id),
    booking_id    BIGINT NULL REFERENCES dbo.bookings(id),
    guest_name    NVARCHAR(200) NULL,
    guest_phone   NVARCHAR(20) NULL,
    note          NVARCHAR(300) NULL,
    status        NVARCHAR(12) NOT NULL DEFAULT 'RECEIVED'
        CONSTRAINT ck_laundry_orders_status CHECK (status IN ('RECEIVED', 'WASHING', 'READY', 'DELIVERED', 'CANCELLED')),
    received_at   DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    delivered_at  DATETIMEOFFSET NULL,
    created_by    BIGINT NULL REFERENCES dbo.users(id),
    CONSTRAINT uq_laundry_orders_tag UNIQUE (lodge_id, tag_number)
);

IF OBJECT_ID('dbo.laundry_order_items', 'U') IS NULL
CREATE TABLE dbo.laundry_order_items (
    id                BIGINT IDENTITY(1,1) PRIMARY KEY,
    order_id          BIGINT NOT NULL REFERENCES dbo.laundry_orders(id),
    service_id        BIGINT NULL REFERENCES dbo.lodge_services(id),
    item_name         NVARCHAR(100) NOT NULL,
    unit_label        NVARCHAR(30) NOT NULL,
    unit_price        DECIMAL(10,2) NOT NULL,
    gst_rate_percent  DECIMAL(5,2) NOT NULL,
    quantity          INT NOT NULL CONSTRAINT ck_laundry_order_items_qty CHECK (quantity > 0)
);

IF COL_LENGTH('dbo.lodge_services', 'is_laundry') IS NULL
    EXEC('ALTER TABLE dbo.lodge_services ADD is_laundry BIT NOT NULL CONSTRAINT df_lodge_services_is_laundry DEFAULT 0');

IF COL_LENGTH('dbo.service_usages', 'laundry_order_id') IS NULL
    EXEC('ALTER TABLE dbo.service_usages ADD laundry_order_id BIGINT NULL REFERENCES dbo.laundry_orders(id)');

-- dbo.expenses.laundry_order_id/linen_movement_id (see migration 135) — added
-- here, not as inline columns on dbo.expenses above, for the same reason
-- service_usages.laundry_order_id is deferred to this point: dbo.expenses is
-- created earlier in this file than dbo.laundry_orders/dbo.linen_movements,
-- so an inline REFERENCES to either would fail on a fresh database.
IF COL_LENGTH('dbo.expenses', 'laundry_order_id') IS NULL
    EXEC('ALTER TABLE dbo.expenses ADD laundry_order_id BIGINT NULL REFERENCES dbo.laundry_orders(id)');

IF COL_LENGTH('dbo.expenses', 'linen_movement_id') IS NULL
    EXEC('ALTER TABLE dbo.expenses ADD linen_movement_id BIGINT NULL REFERENCES dbo.linen_movements(id)');

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_expenses_laundry_order' AND object_id = OBJECT_ID('dbo.expenses'))
CREATE INDEX ix_expenses_laundry_order ON dbo.expenses(laundry_order_id) WHERE laundry_order_id IS NOT NULL;

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_expenses_linen_movement' AND object_id = OBJECT_ID('dbo.expenses'))
CREATE INDEX ix_expenses_linen_movement ON dbo.expenses(linen_movement_id) WHERE linen_movement_id IS NOT NULL;

IF NOT EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'HOUSEKEEPING')
INSERT INTO dbo.roles (lodge_id, role_key, name, description, is_system, permissions) VALUES
    (NULL, 'HOUSEKEEPING', 'Housekeeping', 'Cleans rooms, tracks linen and takes guest laundry.', 1, '["housekeeping.manage"]');

-- Laundry add-on (migration 119): hotel linen and guest laundry, switched on
-- separately from Housekeeping. Properties and roles that had Housekeeping keep
-- laundry, once, together with the column.
IF COL_LENGTH('dbo.lodges', 'has_laundry') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.lodges ADD has_laundry BIT NOT NULL CONSTRAINT df_lodges_has_laundry DEFAULT 0');
    EXEC('UPDATE dbo.lodges SET has_laundry = 1 WHERE has_housekeeping = 1');
    UPDATE dbo.roles
    SET permissions = REPLACE(permissions, '"housekeeping.manage"', '"housekeeping.manage","laundry.manage"')
    WHERE permissions LIKE '%"housekeeping.manage"%' AND permissions NOT LIKE '%"laundry.manage"%';
END

-- Ledgers & accounts add-on (migration 207): its own property flag, off by default.
IF COL_LENGTH('dbo.lodges', 'has_ledgers') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.lodges ADD has_ledgers BIT NOT NULL CONSTRAINT df_lodges_has_ledgers DEFAULT 0');
END

-- Migration 129: Laundry is a deliberate add per property now, not handed to
-- Housekeeping by default. Only the shared default (lodge_id IS NULL) is
-- touched — a lodge with its own saved Housekeeping permissions is untouched.
UPDATE dbo.roles
SET permissions = REPLACE(permissions, '"housekeeping.manage","laundry.manage"', '"housekeeping.manage"')
WHERE lodge_id IS NULL
  AND role_key = 'HOUSEKEEPING'
  AND permissions LIKE '%"housekeeping.manage","laundry.manage"%';

IF COL_LENGTH('dbo.linen_movements', 'washed_by') IS NULL
    EXEC('ALTER TABLE dbo.linen_movements ADD washed_by NVARCHAR(100) NULL');

-- Hotel linen is registered in Asset Inventory and read from there by Laundry
-- (migration 125): a flagged category, a count on the asset, and the asset a
-- laundry linen row stands for.
IF COL_LENGTH('dbo.asset_categories', 'is_linen') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.asset_categories ADD is_linen BIT NOT NULL CONSTRAINT df_asset_categories_is_linen DEFAULT 0');
    EXEC('UPDATE dbo.asset_categories SET is_linen = 1 WHERE LOWER(LTRIM(RTRIM(name))) = ''hotel linen''');
END

IF COL_LENGTH('dbo.assets', 'quantity') IS NULL
    EXEC('ALTER TABLE dbo.assets ADD quantity INT NULL CONSTRAINT ck_assets_quantity CHECK (quantity IS NULL OR quantity >= 0)');

IF COL_LENGTH('dbo.linen_items', 'asset_id') IS NULL
    EXEC('ALTER TABLE dbo.linen_items ADD asset_id BIGINT NULL REFERENCES dbo.assets(id)');

-- Event venues on the Housekeeping board (migration 127): the same state a
-- room has, and a clean or a linen change that can be for a venue.
IF OBJECT_ID('dbo.housekeeping_venues', 'U') IS NULL
CREATE TABLE dbo.housekeeping_venues (
    venue_id            BIGINT NOT NULL PRIMARY KEY REFERENCES dbo.event_venues(id),
    lodge_id            BIGINT NOT NULL REFERENCES dbo.lodges(id),
    last_cleaned_at     DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    needs_cleaning      BIT NOT NULL DEFAULT 0,
    cleaning_started_at DATETIMEOFFSET NULL,
    cleaning_by         BIGINT NULL REFERENCES dbo.users(id),
    out_of_order        BIT NOT NULL DEFAULT 0,
    out_of_order_note   NVARCHAR(300) NULL
);

IF COL_LENGTH('dbo.housekeeping_log', 'venue_id') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.housekeeping_log ADD venue_id BIGINT NULL REFERENCES dbo.event_venues(id)');
    EXEC('ALTER TABLE dbo.housekeeping_log ALTER COLUMN room_id BIGINT NULL');
END

IF COL_LENGTH('dbo.linen_movements', 'venue_id') IS NULL
    EXEC('ALTER TABLE dbo.linen_movements ADD venue_id BIGINT NULL REFERENCES dbo.event_venues(id)');

-- The linen category is called by a word staff use (migration 126).
UPDATE c
SET c.name = N'Bedsheets & Towels'
FROM dbo.asset_categories c
WHERE c.is_linen = 1 AND LOWER(LTRIM(RTRIM(c.name))) = 'hotel linen'
  AND NOT EXISTS (SELECT 1 FROM dbo.asset_categories o WHERE o.lodge_id = c.lodge_id AND o.name = N'Bedsheets & Towels');

-- Guest laundry comes back from the wash before it is handed over (migration 124).
IF COL_LENGTH('dbo.laundry_orders', 'vendor_phone') IS NULL
    EXEC('ALTER TABLE dbo.laundry_orders ADD
            vendor_phone    NVARCHAR(20) NULL,
            washed_back_at  DATETIMEOFFSET NULL');

-- Who washes a guest laundry order and what a vendor charges for it (migration 123).
IF COL_LENGTH('dbo.laundry_orders', 'washed_by') IS NULL
    EXEC('ALTER TABLE dbo.laundry_orders ADD
            washed_by   NVARCHAR(100) NULL,
            wash_charge DECIMAL(10,2) NULL
              CONSTRAINT ck_laundry_orders_wash_charge CHECK (wash_charge IS NULL OR wash_charge >= 0)');

-- What an outside laundry charged for a batch (migration 122). Written on the
-- batch's first movement row only; sum it, never average it.
IF COL_LENGTH('dbo.linen_movements', 'wash_charge') IS NULL
    EXEC('ALTER TABLE dbo.linen_movements ADD wash_charge DECIMAL(10,2) NULL
            CONSTRAINT ck_linen_movements_wash_charge CHECK (wash_charge IS NULL OR wash_charge >= 0)');

-- Linen handover (migration 121): linen changed in a room waits until the
-- laundry marks it received.
IF COL_LENGTH('dbo.linen_movements', 'handover_at') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.linen_movements ADD
            handover_at DATETIMEOFFSET NULL,
            handover_by BIGINT NULL REFERENCES dbo.users(id),
            log_id      BIGINT NULL REFERENCES dbo.housekeeping_log(id)');
    EXEC('UPDATE dbo.linen_movements SET handover_at = created_at WHERE kind = ''CHANGED''');
END

-- Housekeeping issues (migration 120): a problem or found item reported when a
-- room is finished stays open until the desk closes it.
IF COL_LENGTH('dbo.housekeeping_log', 'issue_resolved_at') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.housekeeping_log ADD
            issue_resolved_at DATETIMEOFFSET NULL,
            issue_resolved_by BIGINT NULL REFERENCES dbo.users(id),
            issue_resolution  NVARCHAR(300) NULL,
            found_closed_at   DATETIMEOFFSET NULL,
            found_closed_by   BIGINT NULL REFERENCES dbo.users(id),
            found_resolution  NVARCHAR(300) NULL,
            blocked_room      BIT NOT NULL CONSTRAINT df_housekeeping_log_blocked DEFAULT 0');
    EXEC('UPDATE dbo.housekeeping_log SET issue_resolved_at = done_at
          WHERE issues IS NOT NULL AND done_at < DATEADD(DAY, -7, SYSDATETIMEOFFSET())');
    EXEC('UPDATE dbo.housekeeping_log SET found_closed_at = done_at
          WHERE lost_found IS NOT NULL AND done_at < DATEADD(DAY, -7, SYSDATETIMEOFFSET())');
END

IF NOT EXISTS (SELECT 1 FROM dbo.roles WHERE lodge_id IS NULL AND role_key = 'LAUNDRY')
INSERT INTO dbo.roles (lodge_id, role_key, name, description, is_system, permissions) VALUES
    (NULL, 'LAUNDRY', 'Laundry', 'Sends hotel linen for washing, receives it back and takes guest laundry.', 1, '["laundry.manage"]');

-- One record per real person (migration 130), not per stay or per booking.
-- Matched by phone within a lodge. Room-side and event-side activity are kept
-- as separate column pairs, same shape as invoices/advance_receipts already
-- keeping booking_id and event_booking_id side by side.
IF OBJECT_ID('dbo.customers', 'U') IS NULL
CREATE TABLE dbo.customers (
    id                 BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id           BIGINT NOT NULL REFERENCES dbo.lodges(id),

    phone              NVARCHAR(20) NOT NULL,
    name               NVARCHAR(200) NOT NULL,
    email              NVARCHAR(255) NULL,

    id_proof_type      NVARCHAR(30) NULL,
    id_proof_number    NVARCHAR(50) NULL,
    id_proof_document  NVARCHAR(255) NULL,

    notes              NVARCHAR(1000) NULL,

    loyalty_points     INT NOT NULL CONSTRAINT df_customers_loyalty_points DEFAULT 0,
    marketing_opt_in   BIT NOT NULL CONSTRAINT df_customers_marketing_opt_in DEFAULT 0,
    tags               NVARCHAR(500) NULL,

    total_stays        INT NOT NULL CONSTRAINT df_customers_total_stays DEFAULT 0,
    total_room_spend   DECIMAL(12,2) NOT NULL CONSTRAINT df_customers_total_room_spend DEFAULT 0,
    last_stay_date     DATE NULL,

    total_events       INT NOT NULL CONSTRAINT df_customers_total_events DEFAULT 0,
    total_event_spend  DECIMAL(12,2) NOT NULL CONSTRAINT df_customers_total_event_spend DEFAULT 0,
    last_event_date    DATE NULL,

    created_at         DATETIMEOFFSET NOT NULL CONSTRAINT df_customers_created_at DEFAULT SYSDATETIMEOFFSET(),
    updated_at         DATETIMEOFFSET NOT NULL CONSTRAINT df_customers_updated_at DEFAULT SYSDATETIMEOFFSET(),

    CONSTRAINT uq_customers_lodge_phone UNIQUE (lodge_id, phone)
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_customers_lodge_name' AND object_id = OBJECT_ID('dbo.customers'))
    CREATE INDEX ix_customers_lodge_name ON dbo.customers(lodge_id, name);

-- Links bookings and event bookings back to the customer they belong to
-- (migration 131). Independent, nullable columns, not mutually exclusive on
-- the customer side: one customer can have rows in both.
IF COL_LENGTH('dbo.bookings', 'customer_id') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD customer_id BIGINT NULL REFERENCES dbo.customers(id)');

IF COL_LENGTH('dbo.booking_guests', 'customer_id') IS NULL
    EXEC('ALTER TABLE dbo.booking_guests ADD customer_id BIGINT NULL REFERENCES dbo.customers(id)');

IF COL_LENGTH('dbo.event_bookings', 'customer_id') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD customer_id BIGINT NULL REFERENCES dbo.customers(id)');

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_bookings_customer' AND object_id = OBJECT_ID('dbo.bookings'))
    CREATE INDEX ix_bookings_customer ON dbo.bookings(customer_id) WHERE customer_id IS NOT NULL;

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_booking_guests_customer' AND object_id = OBJECT_ID('dbo.booking_guests'))
    CREATE INDEX ix_booking_guests_customer ON dbo.booking_guests(customer_id) WHERE customer_id IS NOT NULL;

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_event_bookings_customer' AND object_id = OBJECT_ID('dbo.event_bookings'))
    CREATE INDEX ix_event_bookings_customer ON dbo.event_bookings(customer_id) WHERE customer_id IS NOT NULL;

-- date_of_birth (138): optional, entered by hand on the profile — NULL means
-- "not on file", not "no birthday". last_birthday_wished_at is the sweep's
-- dedup (birthdayWishes.service.js): NULL or not already this calendar year
-- is what lets a customer be wished again next year without a special case.
IF COL_LENGTH('dbo.customers', 'date_of_birth') IS NULL
    EXEC('ALTER TABLE dbo.customers ADD date_of_birth DATE NULL');

IF COL_LENGTH('dbo.customers', 'last_birthday_wished_at') IS NULL
    EXEC('ALTER TABLE dbo.customers ADD last_birthday_wished_at DATE NULL');

-- customers.manage granted to whichever role already holds guests.view
-- (migration 132) — adding a permission to the catalog doesn't retroactively
-- put it on any role's stored permissions array.
UPDATE dbo.roles
SET permissions = REPLACE(permissions, '"guests.view"', '"guests.view","customers.manage"')
WHERE permissions LIKE '%"guests.view"%' AND permissions NOT LIKE '%"customers.manage"%';

-- A photo of the service — private pool, gaming area, spa — shown on its card
-- in Services & prices (migration 133). Filename only, under
-- uploads/service-images, the same way a dish photo is referenced.
IF COL_LENGTH('dbo.lodge_services', 'image_filename') IS NULL
    EXEC('ALTER TABLE dbo.lodge_services ADD image_filename NVARCHAR(255) NULL');

-- last_seen (139): set on every sign-in and session renewal (auth.service.js's
-- loginWithRoles and refresh) so the superadmin panel can show when a login
-- was last actually used. NULL means "never signed in".
IF COL_LENGTH('dbo.users', 'last_seen') IS NULL
    EXEC('ALTER TABLE dbo.users ADD last_seen DATETIMEOFFSET NULL');

-- hero_image_path (145): the public page's hero background, set by an owner
-- or Vengurla Tech staff. NULL falls back to the first room/venue photo, as
-- the page always has. Relative to the uploads root, not a URL, matching
-- logo_path.
IF COL_LENGTH('dbo.lodges', 'hero_image_path') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD hero_image_path NVARCHAR(500) NULL');

-- lodge_enquiries (147): what the public page's Enquire modal stores instead
-- of only opening WhatsApp. reference_code is shown to the guest; rows are
-- purged after 30 days by the sweep in server.js.
IF OBJECT_ID('dbo.lodge_enquiries', 'U') IS NULL
CREATE TABLE dbo.lodge_enquiries (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    reference_code NVARCHAR(16) NOT NULL,
    kind           NVARCHAR(10) NOT NULL CONSTRAINT ck_lodge_enquiries_kind CHECK (kind IN ('ROOM', 'EVENT', 'GENERAL', 'SERVICE')),
    name           NVARCHAR(120) NOT NULL,
    phone          NVARCHAR(20) NOT NULL,
    check_in_date  DATE NULL,
    check_out_date DATE NULL,
    event_date     DATE NULL,
    event_type     NVARCHAR(60) NULL,
    room_type_id   BIGINT NULL,
    venue_id       BIGINT NULL,
    guests         INT NULL,
    addon_ids      NVARCHAR(500) NULL,
    notes          NVARCHAR(1000) NULL,
    status         NVARCHAR(12) NOT NULL CONSTRAINT df_lodge_enquiries_status DEFAULT 'NEW'
                   CONSTRAINT ck_lodge_enquiries_status CHECK (status IN ('NEW', 'CONTACTED', 'CONVERTED', 'CLOSED')),
    created_at     DATETIMEOFFSET NOT NULL CONSTRAINT df_lodge_enquiries_created DEFAULT SYSDATETIMEOFFSET(),
    handled_by     BIGINT NULL,
    handled_at     DATETIMEOFFSET NULL
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_lodge_enquiries_ref' AND object_id = OBJECT_ID('dbo.lodge_enquiries'))
CREATE UNIQUE INDEX uq_lodge_enquiries_ref ON dbo.lodge_enquiries(reference_code);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_lodge_enquiries_lodge_status' AND object_id = OBJECT_ID('dbo.lodge_enquiries'))
CREATE INDEX ix_lodge_enquiries_lodge_status ON dbo.lodge_enquiries(lodge_id, status, created_at DESC);

-- converted_booking_id / converted_event_booking_id (156): which booking, if
-- any, this enquiry turned into — set in the same transaction as
-- createBooking/createEventBooking when it is given an enquiryId, so a
-- conversion and the booking it means can never disagree.
IF COL_LENGTH('dbo.lodge_enquiries', 'converted_booking_id') IS NULL
    EXEC('ALTER TABLE dbo.lodge_enquiries ADD converted_booking_id BIGINT NULL REFERENCES dbo.bookings(id)');

IF COL_LENGTH('dbo.lodge_enquiries', 'converted_event_booking_id') IS NULL
    EXEC('ALTER TABLE dbo.lodge_enquiries ADD converted_event_booking_id BIGINT NULL REFERENCES dbo.event_bookings(id)');

-- summary dropped (157): the composed free-text message is no longer
-- stored — everything it said is already captured structurally.
IF COL_LENGTH('dbo.lodge_enquiries', 'summary') IS NOT NULL
    EXEC('ALTER TABLE dbo.lodge_enquiries DROP COLUMN summary');

-- enquiries.manage granted to whichever role already holds bookings.manage
-- (migration 148).
UPDATE dbo.roles
SET permissions = REPLACE(permissions, '"bookings.manage"', '"bookings.manage","enquiries.manage"')
WHERE permissions LIKE '%"bookings.manage"%' AND permissions NOT LIKE '%"enquiries.manage"%';

-- Booking numbers (149, reshaped by 150): <HOTEL><YY><MM><SEQ>, e.g.
-- SKR2610001. lodges.booking_code is the hotel's platform-unique code, 3-4
-- LETTERS (set by Vengurla Tech staff); booking_sequences hands out each
-- hotel's running number atomically inside the booking's transaction, one row
-- per hotel per MONTH (seq_date holds the month's first day); and
-- bookings.booking_number is written once and never recalculated. Migrations
-- 149 and 150 also backfill codes and numbers for databases that already hold
-- hotels and bookings — a database built from this file has none yet.
IF COL_LENGTH('dbo.lodges', 'booking_code') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD booking_code NVARCHAR(4) NULL');

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_lodges_booking_code' AND object_id = OBJECT_ID('dbo.lodges'))
    EXEC('CREATE UNIQUE INDEX uq_lodges_booking_code ON dbo.lodges(booking_code) WHERE booking_code IS NOT NULL');

IF OBJECT_ID('dbo.booking_sequences', 'U') IS NULL
CREATE TABLE dbo.booking_sequences (
    lodge_id    BIGINT NOT NULL REFERENCES dbo.lodges(id),
    seq_date    DATE NOT NULL,
    next_number INT NOT NULL,
    CONSTRAINT pk_booking_sequences PRIMARY KEY (lodge_id, seq_date)
);

IF COL_LENGTH('dbo.bookings', 'booking_number') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD booking_number NVARCHAR(32) NULL');

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_bookings_booking_number' AND object_id = OBJECT_ID('dbo.bookings'))
    EXEC('CREATE UNIQUE INDEX uq_bookings_booking_number ON dbo.bookings(booking_number) WHERE booking_number IS NOT NULL');

-- Event numbers (151): E-<HOTEL><YY><MM><SEQ>, e.g. E-SKR2610001. Same shape
-- as a stay's number but on their own counter (event_sequences, one row per
-- hotel per month, seq_date = the month's first day) and with an "E-" in
-- front, which only event numbers carry, so the two can never collide.
-- event_bookings.event_number is written once at creation and never
-- recalculated. Migration 151 backfills existing events.
IF OBJECT_ID('dbo.event_sequences', 'U') IS NULL
CREATE TABLE dbo.event_sequences (
    lodge_id    BIGINT NOT NULL REFERENCES dbo.lodges(id),
    seq_date    DATE NOT NULL,
    next_number INT NOT NULL,
    CONSTRAINT pk_event_sequences PRIMARY KEY (lodge_id, seq_date)
);

IF COL_LENGTH('dbo.event_bookings', 'event_number') IS NULL
    EXEC('ALTER TABLE dbo.event_bookings ADD event_number NVARCHAR(32) NULL');

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_event_bookings_event_number' AND object_id = OBJECT_ID('dbo.event_bookings'))
    EXEC('CREATE UNIQUE INDEX uq_event_bookings_event_number ON dbo.event_bookings(event_number) WHERE event_number IS NOT NULL');

-- Corrections made in place to an issued invoice (159). Mirrors the migration.
IF OBJECT_ID('dbo.invoice_revisions', 'U') IS NULL
CREATE TABLE dbo.invoice_revisions (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    invoice_id     BIGINT NOT NULL REFERENCES dbo.invoices(id),
    reason         NVARCHAR(200) NOT NULL,
    before_json    NVARCHAR(MAX) NOT NULL,
    after_json     NVARCHAR(MAX) NOT NULL,
    extra_collected DECIMAL(10,2) NOT NULL DEFAULT 0,
    refund_due     DECIMAL(10,2) NOT NULL DEFAULT 0,
    revised_by     BIGINT NULL REFERENCES dbo.users(id),
    revised_at     DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_invoice_revisions_invoice' AND object_id = OBJECT_ID('dbo.invoice_revisions'))
CREATE INDEX ix_invoice_revisions_invoice ON dbo.invoice_revisions(invoice_id);

-- Per-property switch for correcting checked-out, billed stays (160). Mirrors the migration.
IF COL_LENGTH('dbo.lodges', 'can_edit_billed_stays') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD can_edit_billed_stays BIT NOT NULL CONSTRAINT df_lodges_can_edit_billed_stays DEFAULT 0');

-- Per-property switch for recording missed past stays (161). Mirrors the migration.
IF COL_LENGTH('dbo.lodges', 'can_add_past_bookings') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD can_add_past_bookings BIT NOT NULL CONSTRAINT df_lodges_can_add_past_bookings DEFAULT 0');

-- Per-property settings for new switches (162). Mirrors the migration.
IF OBJECT_ID('dbo.lodge_settings', 'U') IS NULL
    EXEC('CREATE TABLE dbo.lodge_settings (
        lodge_id         BIGINT NOT NULL CONSTRAINT pk_lodge_settings PRIMARY KEY
                         CONSTRAINT fk_lodge_settings_lodge REFERENCES dbo.lodges(id),
        wa_auto_bill     BIT NOT NULL CONSTRAINT df_lodge_settings_wa_auto_bill DEFAULT 1,
        wa_auto_receipt  BIT NOT NULL CONSTRAINT df_lodge_settings_wa_auto_receipt DEFAULT 0,
        wa_auto_booking  BIT NOT NULL CONSTRAINT df_lodge_settings_wa_auto_booking DEFAULT 1,
        wa_auto_walkin   BIT NOT NULL CONSTRAINT df_lodge_settings_wa_auto_walkin DEFAULT 1,
        wa_auto_cancel   BIT NOT NULL CONSTRAINT df_lodge_settings_wa_auto_cancel DEFAULT 1,
        updated_at       DATETIMEOFFSET NOT NULL CONSTRAINT df_lodge_settings_updated_at DEFAULT SYSDATETIMEOFFSET()
    )');

EXEC('INSERT INTO dbo.lodge_settings (lodge_id)
      SELECT l.id FROM dbo.lodges l
      WHERE NOT EXISTS (SELECT 1 FROM dbo.lodge_settings s WHERE s.lodge_id = l.id)');

-- AI ID-card scan (178). Mirrors the migration.
IF COL_LENGTH('dbo.lodge_settings', 'ai_id_scan') IS NULL
    EXEC('ALTER TABLE dbo.lodge_settings ADD ai_id_scan BIT NOT NULL CONSTRAINT df_lodge_settings_ai_id_scan DEFAULT 0');

IF OBJECT_ID('dbo.ai_scan_log', 'U') IS NULL
    EXEC('CREATE TABLE dbo.ai_scan_log (
        id            BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT pk_ai_scan_log PRIMARY KEY,
        lodge_id      BIGINT NOT NULL CONSTRAINT fk_ai_scan_log_lodge REFERENCES dbo.lodges(id),
        user_id       BIGINT NULL,
        image_count   INT NOT NULL,
        input_tokens  INT NULL,
        output_tokens INT NULL,
        status        NVARCHAR(10) NOT NULL,
        created_at    DATETIMEOFFSET NOT NULL CONSTRAINT df_ai_scan_log_created_at DEFAULT SYSDATETIMEOFFSET()
    )');

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_ai_scan_log_lodge_created')
    EXEC('CREATE INDEX ix_ai_scan_log_lodge_created ON dbo.ai_scan_log (lodge_id, created_at)');

-- AI scan credit in Claude tokens (200). Mirrors the migration.
IF COL_LENGTH('dbo.lodge_settings', 'ai_scan_credits') IS NULL
    EXEC('ALTER TABLE dbo.lodge_settings ADD ai_scan_credits BIGINT NOT NULL CONSTRAINT df_lodge_settings_ai_scan_credits DEFAULT 0');

-- Bar module (163). Separate from the restaurant on purpose: own menu, orders,
-- bills and stock, so no restaurant report (food-orders, GST, collections,
-- P&L) ever sees a bar sale. Stock is kept only in ml; bottles are derived.
-- Remember: the same change must also land in src/config/schema.sql.

-- Owner roles get the bar permissions once, together with the column, so an
-- owner who later removes one is not overruled on a re-run.
IF COL_LENGTH('dbo.lodges', 'has_bar') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.lodges ADD has_bar BIT NOT NULL CONSTRAINT df_lodges_has_bar DEFAULT 0');
    UPDATE dbo.roles
    SET permissions = LEFT(permissions, LEN(permissions) - 1) + ',"bar.manage","bar.bill","bar.report"]'
    WHERE role_key = 'OWNER' AND permissions LIKE '%]' AND permissions NOT LIKE '%"bar.manage"%';
END

-- Bar tax % (alcohol is excise/VAT, not GST, so it is a plain per-lodge rate,
-- prices are tax-inclusive) and the low-stock limit used when a product has none.
IF COL_LENGTH('dbo.lodges', 'bar_tax_percent') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD bar_tax_percent DECIMAL(5,2) NOT NULL CONSTRAINT df_lodges_bar_tax DEFAULT 0');
IF COL_LENGTH('dbo.lodges', 'bar_default_low_stock_ml') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD bar_default_low_stock_ml INT NULL');

IF OBJECT_ID('dbo.bar_categories', 'U') IS NULL
CREATE TABLE dbo.bar_categories (
    id          BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id    BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name        NVARCHAR(100) NOT NULL,
    sort_order  INT NOT NULL DEFAULT 0,
    is_active   BIT NOT NULL DEFAULT 1,
    CONSTRAINT uq_bar_categories UNIQUE (lodge_id, name)
);

-- One row per physical stock item (a bottle brand/size). stock_ml never goes below zero:
-- bar.service.js moveStock refuses a sale, wastage or removal that would take it there.
IF OBJECT_ID('dbo.bar_products', 'U') IS NULL
CREATE TABLE dbo.bar_products (
    id           BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id     BIGINT NOT NULL REFERENCES dbo.lodges(id),
    category_id  BIGINT NULL REFERENCES dbo.bar_categories(id),
    name         NVARCHAR(150) NOT NULL,
    brand        NVARCHAR(100) NULL,
    bottle_ml    INT NOT NULL CHECK (bottle_ml > 0),
    stock_ml     INT NOT NULL DEFAULT 0,
    low_stock_ml INT NULL,
    is_active    BIT NOT NULL DEFAULT 1,
    created_at   DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

-- A selling size of a product: 30 ml, 60 ml, Half, Full ...
IF OBJECT_ID('dbo.bar_menu_items', 'U') IS NULL
CREATE TABLE dbo.bar_menu_items (
    id            BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id      BIGINT NOT NULL REFERENCES dbo.lodges(id),
    product_id    BIGINT NOT NULL REFERENCES dbo.bar_products(id),
    size_label    NVARCHAR(50) NOT NULL,
    ml_per_unit   INT NOT NULL CHECK (ml_per_unit > 0),
    price         DECIMAL(10,2) NOT NULL CHECK (price >= 0),
    is_available  BIT NOT NULL DEFAULT 1,
    is_active     BIT NOT NULL DEFAULT 1
);

IF OBJECT_ID('dbo.bar_stock_movements', 'U') IS NULL
CREATE TABLE dbo.bar_stock_movements (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    product_id     BIGINT NOT NULL REFERENCES dbo.bar_products(id),
    change_ml      INT NOT NULL,
    balance_after  INT NOT NULL,
    reason         NVARCHAR(20) NOT NULL
                   CHECK (reason IN ('OPENING','PURCHASE','SALE','ADJUSTMENT','WASTAGE','REVERSAL')),
    ref_order_id   BIGINT NULL,
    note           NVARCHAR(200) NULL,
    created_by     BIGINT NULL,
    created_at     DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

IF OBJECT_ID('dbo.bar_orders', 'U') IS NULL
CREATE TABLE dbo.bar_orders (
    id                   BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id             BIGINT NOT NULL REFERENCES dbo.lodges(id),
    order_date           DATE NOT NULL,
    order_number         INT NOT NULL,
    source               NVARCHAR(10) NOT NULL CHECK (source IN ('COUNTER','TABLE','ROOM')),
    table_id             BIGINT NULL,
    room_id              BIGINT NULL,
    booking_id           BIGINT NULL,
    restaurant_order_id  BIGINT NULL,
    guest_name           NVARCHAR(100) NULL,
    guest_phone          NVARCHAR(20) NULL,
    status               NVARCHAR(10) NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN','BILLED','CANCELLED')),
    subtotal             DECIMAL(10,2) NOT NULL DEFAULT 0,
    bill_id              BIGINT NULL,
    created_by           BIGINT NULL,
    created_at           DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);

IF OBJECT_ID('dbo.bar_order_items', 'U') IS NULL
CREATE TABLE dbo.bar_order_items (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    order_id       BIGINT NOT NULL REFERENCES dbo.bar_orders(id),
    menu_item_id   BIGINT NOT NULL REFERENCES dbo.bar_menu_items(id),
    product_id     BIGINT NOT NULL REFERENCES dbo.bar_products(id),
    item_name      NVARCHAR(200) NOT NULL,
    size_label     NVARCHAR(50) NOT NULL,
    ml_per_unit    INT NOT NULL,
    unit_price     DECIMAL(10,2) NOT NULL,
    quantity       INT NOT NULL CHECK (quantity > 0),
    line_total     DECIMAL(10,2) NOT NULL,
    is_cancelled   BIT NOT NULL DEFAULT 0
);

IF OBJECT_ID('dbo.bar_bills', 'U') IS NULL
CREATE TABLE dbo.bar_bills (
    id              BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id        BIGINT NOT NULL REFERENCES dbo.lodges(id),
    bill_seq        INT NOT NULL,
    bill_date       DATE NOT NULL,
    subtotal        DECIMAL(10,2) NOT NULL,
    tax_percent     DECIMAL(5,2) NOT NULL,
    tax_amount      DECIMAL(10,2) NOT NULL,
    total           DECIMAL(10,2) NOT NULL,
    customer_name   NVARCHAR(100) NULL,
    customer_phone  NVARCHAR(20) NULL,
    created_by      BIGINT NULL,
    created_at      DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_bar_bills_seq UNIQUE (lodge_id, bill_seq)
);

-- Free-text extras added at billing (JSON [{label, amount}]); inside subtotal, taxed as drinks.
IF COL_LENGTH('dbo.bar_bills', 'extra_charges') IS NULL
    EXEC('ALTER TABLE dbo.bar_bills ADD extra_charges NVARCHAR(MAX) NULL');

IF OBJECT_ID('dbo.bar_bill_payments', 'U') IS NULL
CREATE TABLE dbo.bar_bill_payments (
    id         BIGINT IDENTITY(1,1) PRIMARY KEY,
    bill_id    BIGINT NOT NULL REFERENCES dbo.bar_bills(id),
    method     NVARCHAR(10) NOT NULL CHECK (method IN ('CASH','UPI','CARD')),
    amount     DECIMAL(10,2) NOT NULL CHECK (amount > 0),
    reference  NVARCHAR(100) NULL
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_bar_orders_lodge' AND object_id = OBJECT_ID('dbo.bar_orders'))
CREATE INDEX ix_bar_orders_lodge ON dbo.bar_orders(lodge_id, status, order_date);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_bar_moves_product' AND object_id = OBJECT_ID('dbo.bar_stock_movements'))
CREATE INDEX ix_bar_moves_product ON dbo.bar_stock_movements(product_id, id DESC);

-- Bar orders get a delivery step, can carry restaurant food, and captains get
-- their own bar.take permission (164). Remember: the same change must also land
-- in src/config/schema.sql.
--
-- Food on a bar order is a normal food_orders row (so the kitchen queue, the
-- ready/deliver flow and recipe stock all work) tagged with the bar order it
-- belongs to. Tagged rows are left out of every restaurant billing screen and
-- report; the bar bill and the bar report include them.

IF COL_LENGTH('dbo.bar_order_items', 'delivered_at') IS NULL
    EXEC('ALTER TABLE dbo.bar_order_items ADD delivered_at DATETIMEOFFSET NULL');

IF COL_LENGTH('dbo.bar_orders', 'food_subtotal') IS NULL
    EXEC('ALTER TABLE dbo.bar_orders ADD food_subtotal DECIMAL(10,2) NOT NULL CONSTRAINT df_bar_orders_food_subtotal DEFAULT 0');

IF COL_LENGTH('dbo.bar_bills', 'food_subtotal') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.bar_bills ADD food_subtotal DECIMAL(10,2) NOT NULL CONSTRAINT df_bar_bills_food_subtotal DEFAULT 0');
    EXEC('ALTER TABLE dbo.bar_bills ADD food_tax_percent DECIMAL(5,2) NOT NULL CONSTRAINT df_bar_bills_food_tax_pct DEFAULT 0');
    EXEC('ALTER TABLE dbo.bar_bills ADD food_tax_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_bar_bills_food_tax_amt DEFAULT 0');
END

-- bar.take once, together with the column, so a role an owner later trims is not
-- overruled on a re-run. Gated by hasBar like every bar permission.
IF COL_LENGTH('dbo.food_orders', 'bar_order_id') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.food_orders ADD bar_order_id BIGINT NULL');
    UPDATE dbo.roles
    SET permissions = LEFT(permissions, LEN(permissions) - 1) + ',"bar.take"]'
    WHERE role_key IN ('OWNER', 'CAPTAIN') AND permissions LIKE '%]' AND permissions NOT LIKE '%"bar.take"%';
END

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_food_orders_bar_order' AND object_id = OBJECT_ID('dbo.food_orders'))
    EXEC('CREATE INDEX ix_food_orders_bar_order ON dbo.food_orders(bar_order_id) WHERE bar_order_id IS NOT NULL');

-- Booking edit log (165): who/device behind each booking write.
IF OBJECT_ID('dbo.booking_edit_log', 'U') IS NULL
CREATE TABLE dbo.booking_edit_log (
    id          BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id    BIGINT NOT NULL,
    booking_id  BIGINT NULL,
    user_id     BIGINT NULL,
    user_role   NVARCHAR(20) NULL,
    device_id   NVARCHAR(64) NULL,
    client_ip   NVARCHAR(45) NULL,
    action      NVARCHAR(200) NOT NULL,   -- "PATCH /bookings/:id/check-out"
    fields      NVARCHAR(1000) NULL,      -- body field names only, never values
    created_at  DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME()
);

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_booking_edit_log_booking' AND object_id = OBJECT_ID('dbo.booking_edit_log'))
    EXEC('CREATE INDEX ix_booking_edit_log_booking ON dbo.booking_edit_log(booking_id, created_at DESC)');

-- What changed, device description, restated invoice (174). Mirrors the migration.
IF COL_LENGTH('dbo.booking_edit_log', 'device_info') IS NULL
    EXEC('ALTER TABLE dbo.booking_edit_log ADD device_info NVARCHAR(200) NULL');
IF COL_LENGTH('dbo.booking_edit_log', 'changes') IS NULL
    EXEC('ALTER TABLE dbo.booking_edit_log ADD changes NVARCHAR(MAX) NULL');
IF COL_LENGTH('dbo.booking_edit_log', 'invoice_id') IS NULL
    EXEC('ALTER TABLE dbo.booking_edit_log ADD invoice_id BIGINT NULL');

-- Bar orders can be marked "ready to bill" (captain / reception), and reception
-- gets the bar order and billing permissions (165). Remember: the same change
-- must also land in src/config/schema.sql.
--
-- Roles are touched once, together with the column, so a role an owner later
-- trims is not overruled on a re-run. Owners are always granted the bar
-- permissions in code (roles.service getEffectiveRole).
IF COL_LENGTH('dbo.bar_orders', 'ready_to_bill_at') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.bar_orders ADD ready_to_bill_at DATETIMEOFFSET NULL');
    UPDATE dbo.roles
    SET permissions = LEFT(permissions, LEN(permissions) - 1) + ',"bar.take"]'
    WHERE role_key = 'RECEPTION' AND permissions LIKE '%]' AND permissions NOT LIKE '%"bar.take"%';
    UPDATE dbo.roles
    SET permissions = LEFT(permissions, LEN(permissions) - 1) + ',"bar.bill"]'
    WHERE role_key = 'RECEPTION' AND permissions LIKE '%]' AND permissions NOT LIKE '%"bar.bill"%';
END

-- Restaurant bills get a series of their own (167): numbered <booking code>R<n>
-- (for example SKR12), separate from the room/stay run. Allocation is the same
-- atomic UPDATE on dbo.invoice_series, under a new 'FOOD' series type. Bills
-- already issued keep the numbers they were printed with.
-- Remember: the same change must also land in src/config/schema.sql.
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_invoice_series_type')
ALTER TABLE dbo.invoice_series DROP CONSTRAINT ck_invoice_series_type;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_invoice_series_type')
ALTER TABLE dbo.invoice_series ADD CONSTRAINT ck_invoice_series_type
    CHECK (series_type IN ('GST', 'NON_GST', 'ADVANCE', 'FOOD'));
GO

-- Bar orders can be posted to a guest's room (stay) bill (168). Remember: the same
-- change must also land in src/config/schema.sql.
--
-- A bar order on the room bill is carried by the stay invoice like a service use:
-- on_room_bill marks it parked, invoice_id says which bill billed it, voided_invoice_id
-- keeps the link after a void. The stay invoice gets its own Bar line: drinks at the
-- bar's plain tax %, restaurant dishes at food GST. Neither lands in the food or service
-- columns, so restaurant revenue and the GST register are not changed by bar sales.
IF COL_LENGTH('dbo.bar_orders', 'on_room_bill') IS NULL
    EXEC('ALTER TABLE dbo.bar_orders ADD on_room_bill BIT NOT NULL CONSTRAINT df_bar_orders_on_room_bill DEFAULT 0');
GO

IF COL_LENGTH('dbo.bar_orders', 'invoice_id') IS NULL
    EXEC('ALTER TABLE dbo.bar_orders ADD invoice_id BIGINT NULL CONSTRAINT fk_bar_orders_invoice REFERENCES dbo.invoices(id)');
GO

IF COL_LENGTH('dbo.bar_orders', 'voided_invoice_id') IS NULL
    EXEC('ALTER TABLE dbo.bar_orders ADD voided_invoice_id BIGINT NULL CONSTRAINT fk_bar_orders_voided_invoice REFERENCES dbo.invoices(id)');
GO

IF COL_LENGTH('dbo.invoices', 'bar_subtotal') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.invoices ADD bar_subtotal DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_bar_subtotal DEFAULT 0');
    EXEC('ALTER TABLE dbo.invoices ADD bar_food_subtotal DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_bar_food_subtotal DEFAULT 0');
    EXEC('ALTER TABLE dbo.invoices ADD bar_tax_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_bar_tax_amount DEFAULT 0');
    EXEC('ALTER TABLE dbo.invoices ADD bar_food_tax_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_bar_food_tax_amount DEFAULT 0');
END
GO

-- Plain numbers for every bill series (169). Restaurant bills run 1, 2, 3 on their own
-- (invoice_series type FOOD), apart from the room/stay/event run, so the same number can
-- exist once in each series. The uniqueness rule becomes per series: number_series is
-- 'MAIN' for every existing bill and 'FOOD' for restaurant bills issued from now on.
-- Remember: the same change must also land in src/config/schema.sql.
IF COL_LENGTH('dbo.invoices', 'number_series') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD number_series NVARCHAR(10) NOT NULL CONSTRAINT df_invoices_number_series DEFAULT ''MAIN''');
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_invoices_lodge_series_number' AND object_id = OBJECT_ID('dbo.invoices'))
    CREATE UNIQUE INDEX uq_invoices_lodge_series_number ON dbo.invoices(lodge_id, number_series, invoice_number);
GO

IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_invoices_lodge_number' AND object_id = OBJECT_ID('dbo.invoices'))
    DROP INDEX uq_invoices_lodge_number ON dbo.invoices;
GO

-- Separate table setup for the bar (170). dining_tables gets an area: 'RESTAURANT' for every
-- existing row, 'BAR' for tables set up under Bar. A label is unique per area, so the bar can
-- have its own "T1". Remember: the same change must also land in src/config/schema.sql.
IF COL_LENGTH('dbo.dining_tables', 'area') IS NULL
    EXEC('ALTER TABLE dbo.dining_tables ADD area NVARCHAR(10) NOT NULL CONSTRAINT df_dining_tables_area DEFAULT ''RESTAURANT'' CONSTRAINT ck_dining_tables_area CHECK (area IN (''RESTAURANT'',''BAR''))');
GO

IF EXISTS (SELECT 1 FROM sys.key_constraints WHERE name = 'uq_dining_tables_lodge_label' AND parent_object_id = OBJECT_ID('dbo.dining_tables'))
    ALTER TABLE dbo.dining_tables DROP CONSTRAINT uq_dining_tables_lodge_label;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_dining_tables_lodge_area_label' AND object_id = OBJECT_ID('dbo.dining_tables'))
    CREATE UNIQUE INDEX uq_dining_tables_lodge_area_label ON dbo.dining_tables(lodge_id, area, label);
GO

-- Customer tags (171). A table can hold several customers, each billed on their own. Every
-- food and bar order may carry a short customer tag ("Anil", "Customer 2"); open orders on
-- a table are grouped by it. Untagged orders stay one group, so nothing changes until a tag
-- is used. Remember: the same change must also land in src/config/schema.sql.
IF COL_LENGTH('dbo.food_orders', 'customer_tag') IS NULL
    EXEC('ALTER TABLE dbo.food_orders ADD customer_tag NVARCHAR(60) NULL');
GO

IF COL_LENGTH('dbo.bar_orders', 'customer_tag') IS NULL
    EXEC('ALTER TABLE dbo.bar_orders ADD customer_tag NVARCHAR(60) NULL');
GO

-- lodge_quotations (172): saved quotations; see migrations/172_lodge_quotations.sql.
IF OBJECT_ID('dbo.lodge_quotations', 'U') IS NULL
CREATE TABLE dbo.lodge_quotations (
    id                  BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id            BIGINT NOT NULL REFERENCES dbo.lodges(id),
    reference_code      NVARCHAR(16) NOT NULL,
    guest_name          NVARCHAR(120) NULL,
    guest_phone         NVARCHAR(20) NULL,
    check_in_date       DATE NOT NULL,
    last_check_out_date DATE NOT NULL,
    total               DECIMAL(12,2) NOT NULL,
    room_summary        NVARCHAR(300) NOT NULL,
    payload             NVARCHAR(MAX) NOT NULL,
    status              NVARCHAR(10) NOT NULL CONSTRAINT df_lodge_quotations_status DEFAULT 'ACTIVE'
                        CONSTRAINT ck_lodge_quotations_status CHECK (status IN ('ACTIVE', 'BOOKED')),
    booked_booking_id   BIGINT NULL,
    created_by          BIGINT NULL,
    created_at          DATETIMEOFFSET NOT NULL CONSTRAINT df_lodge_quotations_created DEFAULT SYSDATETIMEOFFSET(),
    deleted_at          DATETIMEOFFSET NULL
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_lodge_quotations_ref' AND object_id = OBJECT_ID('dbo.lodge_quotations'))
CREATE UNIQUE INDEX uq_lodge_quotations_ref ON dbo.lodge_quotations(reference_code);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_lodge_quotations_lodge_status' AND object_id = OBJECT_ID('dbo.lodge_quotations'))
CREATE INDEX ix_lodge_quotations_lodge_status ON dbo.lodge_quotations(lodge_id, status, check_in_date);
GO

-- lodge_quotations kinds (179): see migrations/179_quotation_kinds.sql.
IF COL_LENGTH('dbo.lodge_quotations', 'kind') IS NULL
    EXEC('ALTER TABLE dbo.lodge_quotations ADD kind NVARCHAR(10) NOT NULL CONSTRAINT df_lodge_quotations_kind DEFAULT ''ROOM''');
GO
IF COL_LENGTH('dbo.lodge_quotations', 'valid_until') IS NULL
    EXEC('ALTER TABLE dbo.lodge_quotations ADD valid_until DATE NULL');
GO
IF COL_LENGTH('dbo.lodge_quotations', 'booked_ref_id') IS NULL
    EXEC('ALTER TABLE dbo.lodge_quotations ADD booked_ref_id BIGINT NULL');
GO
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID('dbo.lodge_quotations') AND name = 'check_in_date' AND is_nullable = 0)
    EXEC('ALTER TABLE dbo.lodge_quotations ALTER COLUMN check_in_date DATE NULL');
GO
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID('dbo.lodge_quotations') AND name = 'last_check_out_date' AND is_nullable = 0)
    EXEC('ALTER TABLE dbo.lodge_quotations ALTER COLUMN last_check_out_date DATE NULL');
GO
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_lodge_quotations_kind')
    EXEC('ALTER TABLE dbo.lodge_quotations ADD CONSTRAINT ck_lodge_quotations_kind CHECK (kind IN (''ROOM'', ''EVENT'', ''FOOD'', ''BAR''))');
GO

-- lodge_quotations share link (180): see migrations/180_quotation_share.sql.
IF COL_LENGTH('dbo.lodge_quotations', 'share_token') IS NULL
    EXEC('ALTER TABLE dbo.lodge_quotations ADD share_token NVARCHAR(40) NULL, share_file NVARCHAR(80) NULL, share_expires_at DATETIMEOFFSET NULL');
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_lodge_quotations_share' AND object_id = OBJECT_ID('dbo.lodge_quotations'))
    EXEC('CREATE UNIQUE INDEX uq_lodge_quotations_share ON dbo.lodge_quotations(share_token) WHERE share_token IS NOT NULL');
GO

IF COL_LENGTH('dbo.food_orders', 'is_parcel') IS NULL
    EXEC('ALTER TABLE dbo.food_orders ADD is_parcel BIT NOT NULL CONSTRAINT df_food_orders_is_parcel DEFAULT 0');
GO

IF COL_LENGTH('dbo.bar_orders', 'is_parcel') IS NULL
    EXEC('ALTER TABLE dbo.bar_orders ADD is_parcel BIT NOT NULL CONSTRAINT df_bar_orders_is_parcel DEFAULT 0');
GO

IF COL_LENGTH('dbo.food_orders', 'discount_amount') IS NULL
    EXEC('ALTER TABLE dbo.food_orders ADD discount_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_food_orders_discount DEFAULT 0');
GO

IF COL_LENGTH('dbo.bar_orders', 'discount_amount') IS NULL
    EXEC('ALTER TABLE dbo.bar_orders ADD discount_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_bar_orders_discount DEFAULT 0');
GO

IF COL_LENGTH('dbo.bar_bills', 'discount_amount') IS NULL
    EXEC('ALTER TABLE dbo.bar_bills ADD discount_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_bar_bills_discount DEFAULT 0');
GO

IF COL_LENGTH('dbo.invoices', 'food_discount_amount') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD food_discount_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_food_discount DEFAULT 0');
GO

IF COL_LENGTH('dbo.invoices', 'bar_discount_amount') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD bar_discount_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_bar_discount DEFAULT 0');
GO

-- Credit bills (181): any bill — room, restaurant, bar or event — can be settled fully or partly "on
-- credit" and collected later. Credit is NOT a payment method: payment_lines / bar_bill_payments keep
-- recording only real money, so the cash-collections reports stay correct. The unpaid part is a
-- receivable, tracked here against a customer (name and phone).
-- Invariant enforced by the services: money collected + credit_amount = amount owed on every bill.
-- Remember: the same change must also land in src/config/schema.sql.

IF OBJECT_ID('dbo.credit_parties', 'U') IS NULL
CREATE TABLE dbo.credit_parties (
    id                  BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    lodge_id            BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name                NVARCHAR(150) NOT NULL,
    phone               NVARCHAR(20) NOT NULL,
    default_credit_days INT NOT NULL CONSTRAINT df_credit_parties_days DEFAULT 0,
    notes               NVARCHAR(500) NULL,
    customer_id         BIGINT NULL REFERENCES dbo.customers(id),
    is_active           BIT NOT NULL CONSTRAINT df_credit_parties_active DEFAULT 1,
    created_by          BIGINT NULL,
    created_at          DATETIMEOFFSET NOT NULL CONSTRAINT df_credit_parties_created DEFAULT SYSDATETIMEOFFSET(),
    updated_at          DATETIMEOFFSET NOT NULL CONSTRAINT df_credit_parties_updated DEFAULT SYSDATETIMEOFFSET()
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_credit_parties_phone' AND object_id = OBJECT_ID('dbo.credit_parties'))
    EXEC('CREATE UNIQUE INDEX uq_credit_parties_phone ON dbo.credit_parties(lodge_id, phone) WHERE phone IS NOT NULL');
GO

-- One row per credit portion of a bill: exactly one of invoice_id / bar_bill_id.
IF OBJECT_ID('dbo.credit_entries', 'U') IS NULL
CREATE TABLE dbo.credit_entries (
    id           BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    lodge_id     BIGINT NOT NULL REFERENCES dbo.lodges(id),
    party_id     BIGINT NOT NULL REFERENCES dbo.credit_parties(id),
    source_type  NVARCHAR(10) NOT NULL CONSTRAINT ck_credit_entries_source CHECK (source_type IN ('ROOM', 'FOOD', 'EVENT', 'BAR', 'SERVICE')),
    invoice_id   BIGINT NULL REFERENCES dbo.invoices(id),
    bar_bill_id  BIGINT NULL REFERENCES dbo.bar_bills(id),
    amount       DECIMAL(10,2) NOT NULL CONSTRAINT ck_credit_entries_amount CHECK (amount > 0),
    paid_amount  DECIMAL(10,2) NOT NULL CONSTRAINT df_credit_entries_paid DEFAULT 0,
    due_date     DATE NULL,
    status       NVARCHAR(10) NOT NULL CONSTRAINT df_credit_entries_status DEFAULT 'OPEN'
                 CONSTRAINT ck_credit_entries_status CHECK (status IN ('OPEN', 'PARTIAL', 'SETTLED', 'VOID')),
    created_by   BIGINT NULL,
    created_at   DATETIMEOFFSET NOT NULL CONSTRAINT df_credit_entries_created DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT ck_credit_entries_one_bill CHECK (
        (invoice_id IS NOT NULL AND bar_bill_id IS NULL) OR (invoice_id IS NULL AND bar_bill_id IS NOT NULL)),
    CONSTRAINT ck_credit_entries_paid CHECK (paid_amount >= 0 AND paid_amount <= amount)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_credit_entries_party' AND object_id = OBJECT_ID('dbo.credit_entries'))
    EXEC('CREATE INDEX ix_credit_entries_party ON dbo.credit_entries(lodge_id, party_id, status) INCLUDE (amount, paid_amount, due_date)');
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_credit_entries_invoice' AND object_id = OBJECT_ID('dbo.credit_entries'))
    EXEC('CREATE UNIQUE INDEX uq_credit_entries_invoice ON dbo.credit_entries(invoice_id) WHERE invoice_id IS NOT NULL AND status <> ''VOID''');
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_credit_entries_bar_bill' AND object_id = OBJECT_ID('dbo.credit_entries'))
    EXEC('CREATE UNIQUE INDEX uq_credit_entries_bar_bill ON dbo.credit_entries(bar_bill_id) WHERE bar_bill_id IS NOT NULL AND status <> ''VOID''');
GO

-- Money received later against a party's credit.
IF OBJECT_ID('dbo.credit_receipts', 'U') IS NULL
CREATE TABLE dbo.credit_receipts (
    id             BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    party_id       BIGINT NOT NULL REFERENCES dbo.credit_parties(id),
    receipt_number NVARCHAR(30) NOT NULL,
    amount         DECIMAL(10,2) NOT NULL CONSTRAINT ck_credit_receipts_amount CHECK (amount > 0),
    method         NVARCHAR(20) NOT NULL CONSTRAINT ck_credit_receipts_method CHECK (method IN ('CASH', 'UPI', 'CARD', 'CHEQUE', 'BANK_TRANSFER')),
    reference      NVARCHAR(64) NULL,
    received_at    DATETIMEOFFSET NOT NULL CONSTRAINT df_credit_receipts_received DEFAULT SYSDATETIMEOFFSET(),
    notes          NVARCHAR(300) NULL,
    status         NVARCHAR(10) NOT NULL CONSTRAINT df_credit_receipts_status DEFAULT 'ACTIVE'
                   CONSTRAINT ck_credit_receipts_status CHECK (status IN ('ACTIVE', 'VOID')),
    void_reason    NVARCHAR(200) NULL,
    voided_at      DATETIMEOFFSET NULL,
    created_by     BIGINT NULL,
    created_at     DATETIMEOFFSET NOT NULL CONSTRAINT df_credit_receipts_created DEFAULT SYSDATETIMEOFFSET()
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_credit_receipts_number' AND object_id = OBJECT_ID('dbo.credit_receipts'))
    EXEC('CREATE UNIQUE INDEX uq_credit_receipts_number ON dbo.credit_receipts(lodge_id, receipt_number)');
GO

IF OBJECT_ID('dbo.credit_receipt_allocations', 'U') IS NULL
CREATE TABLE dbo.credit_receipt_allocations (
    id              BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    receipt_id      BIGINT NOT NULL REFERENCES dbo.credit_receipts(id),
    credit_entry_id BIGINT NOT NULL REFERENCES dbo.credit_entries(id),
    amount          DECIMAL(10,2) NOT NULL CONSTRAINT ck_credit_alloc_amount CHECK (amount > 0)
);
GO

-- What portion of each bill went on credit, and to whom.
IF COL_LENGTH('dbo.invoices', 'credit_amount') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD credit_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_credit_amount DEFAULT 0, credit_party_id BIGINT NULL');
GO
IF COL_LENGTH('dbo.bar_bills', 'credit_amount') IS NULL
    EXEC('ALTER TABLE dbo.bar_bills ADD credit_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_bar_bills_credit_amount DEFAULT 0, credit_party_id BIGINT NULL');
GO

-- Credit permission: receive payments, manage parties, open the Credit page. Putting a bill on credit
-- needs only billing.manage. Applied to the untouched built-in roles; customised roles are left alone.
UPDATE dbo.roles
SET permissions = REPLACE(permissions, '"billing.manage"', '"billing.manage","credit.manage"')
WHERE lodge_id IS NULL AND role_key IN ('OWNER', 'ACCOUNTANT')
  AND permissions LIKE '%"billing.manage"%' AND permissions NOT LIKE '%"credit.manage"%';
GO

-- Form C: the extra particulars Indian law asks for when a foreign national stays
-- (Foreigners Act 1946 / Registration of Foreigners Rules 1992), reported to FRRO within
-- 24h. One row per foreign guest of a stay; booking_guest_id NULL = the booking's primary
-- guest. Also in schema.sql.
IF OBJECT_ID('dbo.guest_foreign_details', 'U') IS NULL
CREATE TABLE dbo.guest_foreign_details (
    id                    BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id              BIGINT NOT NULL REFERENCES dbo.lodges(id),
    booking_id            BIGINT NOT NULL REFERENCES dbo.bookings(id),
    booking_guest_id      BIGINT NULL REFERENCES dbo.booking_guests(id),
    nationality           NVARCHAR(80)  NOT NULL,
    date_of_birth         DATE          NULL,
    gender                NVARCHAR(10)  NULL,
    home_address          NVARCHAR(400) NULL,
    passport_no           NVARCHAR(30)  NOT NULL,
    passport_issue_place  NVARCHAR(80)  NULL,
    passport_issue_date   DATE          NULL,
    passport_expiry       DATE          NULL,
    visa_no               NVARCHAR(30)  NULL,
    visa_type             NVARCHAR(40)  NULL,
    visa_issue_place      NVARCHAR(80)  NULL,
    visa_issue_date       DATE          NULL,
    visa_expiry           DATE          NULL,
    arrived_from          NVARCHAR(120) NULL,
    arrival_date_india    DATE          NULL,
    arrival_port          NVARCHAR(80)  NULL,
    next_destination      NVARCHAR(120) NULL,
    purpose_of_visit      NVARCHAR(120) NULL,
    created_at            DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_guest_foreign_booking' AND object_id = OBJECT_ID('dbo.guest_foreign_details'))
CREATE INDEX ix_guest_foreign_booking ON dbo.guest_foreign_details(booking_id);
GO

-- Accounts ledgers (185): manual vouchers. See migrations/185_accounts_manual_vouchers.sql.
IF OBJECT_ID('dbo.acc_voucher_counters', 'U') IS NULL
CREATE TABLE dbo.acc_voucher_counters (
    lodge_id     BIGINT NOT NULL REFERENCES dbo.lodges(id),
    voucher_type NVARCHAR(10) NOT NULL,
    next_number  INT NOT NULL CONSTRAINT df_acc_voucher_counters_next DEFAULT 1,
    CONSTRAINT pk_acc_voucher_counters PRIMARY KEY (lodge_id, voucher_type)
);
GO

IF OBJECT_ID('dbo.acc_manual_vouchers', 'U') IS NULL
CREATE TABLE dbo.acc_manual_vouchers (
    id             BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    voucher_type   NVARCHAR(10) NOT NULL
        CONSTRAINT ck_acc_manual_vouchers_type CHECK (voucher_type IN ('SALE', 'RECEIPT', 'PAYMENT')),
    voucher_no     NVARCHAR(20) NOT NULL,
    voucher_date   DATE NOT NULL,
    -- SALE: ROOM / EVENT / RESTAURANT / BAR / OTHER. RECEIPT / PAYMENT: a short label the user picks.
    category       NVARCHAR(40) NOT NULL,
    party_name     NVARCHAR(150) NULL,
    description    NVARCHAR(300) NULL,
    amount         DECIMAL(12,2) NOT NULL CONSTRAINT ck_acc_manual_vouchers_amount CHECK (amount > 0),
    -- GST (or other tax) inside amount, for a SALE. Informational; never feeds the GST summary report.
    tax_amount     DECIMAL(12,2) NULL,
    -- NULL only for a SALE left on credit (no money moved yet).
    payment_method NVARCHAR(20) NULL
        CONSTRAINT ck_acc_manual_vouchers_method
        CHECK (payment_method IS NULL OR payment_method IN ('CASH', 'UPI', 'CARD', 'CHEQUE', 'BANK_TRANSFER', 'WALLET', 'OTHER')),
    reference      NVARCHAR(80) NULL,
    status         NVARCHAR(10) NOT NULL CONSTRAINT df_acc_manual_vouchers_status DEFAULT 'ACTIVE'
        CONSTRAINT ck_acc_manual_vouchers_status CHECK (status IN ('ACTIVE', 'CANCELLED')),
    cancel_reason  NVARCHAR(200) NULL,
    cancelled_at   DATETIMEOFFSET NULL,
    created_by     BIGINT NULL,
    created_at     DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_manual_vouchers_created DEFAULT SYSDATETIMEOFFSET(),
    updated_at     DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_manual_vouchers_updated DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_acc_manual_vouchers_no' AND object_id = OBJECT_ID('dbo.acc_manual_vouchers'))
    EXEC('CREATE UNIQUE INDEX uq_acc_manual_vouchers_no ON dbo.acc_manual_vouchers(lodge_id, voucher_no)');
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_acc_manual_vouchers_date' AND object_id = OBJECT_ID('dbo.acc_manual_vouchers'))
    EXEC('CREATE INDEX ix_acc_manual_vouchers_date ON dbo.acc_manual_vouchers(lodge_id, voucher_type, voucher_date)');
GO

-- Staff salaries (186): employees, monthly salary sheet, advances.
--
-- acc_employees is everyone on payroll. user_id links a person who also logs in (dbo.users); staff
-- without a login (cooks, housekeeping) simply have it NULL.
-- acc_salary_entries is one row per employee per month: base + bonus - deductions - advance recovered = net.
-- acc_salary_advances is money handed over ahead of salary; recovered through a month's entry.
--
-- Nothing here is a second set of books. Paying a salary or giving an advance writes an ordinary
-- expense (category "Staff Salaries") with its payment, so Expenses, Money Out and Profit & Loss
-- count it once. expenses.salary_entry_id / salary_advance_id mark those rows (same idea as
-- expenses.laundry_order_id, migration 135) and the unique indexes stop one salary or advance being
-- booked twice.
-- Remember: the same change must also land in src/config/schema.sql.

IF OBJECT_ID('dbo.acc_employees', 'U') IS NULL
CREATE TABLE dbo.acc_employees (
    id             BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    user_id        BIGINT NULL REFERENCES dbo.users(id),
    name           NVARCHAR(150) NOT NULL,
    designation    NVARCHAR(80) NULL,
    phone          NVARCHAR(20) NULL,
    monthly_salary DECIMAL(12,2) NOT NULL CONSTRAINT df_acc_employees_salary DEFAULT 0
        CONSTRAINT ck_acc_employees_salary CHECK (monthly_salary >= 0),
    joining_date   DATE NULL,
    is_active      BIT NOT NULL CONSTRAINT df_acc_employees_active DEFAULT 1,
    notes          NVARCHAR(300) NULL,
    created_at     DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_employees_created DEFAULT SYSDATETIMEOFFSET(),
    updated_at     DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_employees_updated DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_acc_employees_user' AND object_id = OBJECT_ID('dbo.acc_employees'))
    EXEC('CREATE UNIQUE INDEX uq_acc_employees_user ON dbo.acc_employees(lodge_id, user_id) WHERE user_id IS NOT NULL');
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_acc_employees_lodge' AND object_id = OBJECT_ID('dbo.acc_employees'))
    EXEC('CREATE INDEX ix_acc_employees_lodge ON dbo.acc_employees(lodge_id, is_active)');
GO

IF OBJECT_ID('dbo.acc_salary_entries', 'U') IS NULL
CREATE TABLE dbo.acc_salary_entries (
    id                BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    lodge_id          BIGINT NOT NULL REFERENCES dbo.lodges(id),
    employee_id       BIGINT NOT NULL REFERENCES dbo.acc_employees(id),
    -- First day of the month this salary is for.
    period            DATE NOT NULL,
    base_salary       DECIMAL(12,2) NOT NULL CONSTRAINT ck_acc_salary_entries_base CHECK (base_salary >= 0),
    bonus             DECIMAL(12,2) NOT NULL CONSTRAINT df_acc_salary_entries_bonus DEFAULT 0
        CONSTRAINT ck_acc_salary_entries_bonus CHECK (bonus >= 0),
    deductions        DECIMAL(12,2) NOT NULL CONSTRAINT df_acc_salary_entries_ded DEFAULT 0
        CONSTRAINT ck_acc_salary_entries_ded CHECK (deductions >= 0),
    advance_recovered DECIMAL(12,2) NOT NULL CONSTRAINT df_acc_salary_entries_rec DEFAULT 0
        CONSTRAINT ck_acc_salary_entries_rec CHECK (advance_recovered >= 0),
    net_amount        DECIMAL(12,2) NOT NULL CONSTRAINT ck_acc_salary_entries_net CHECK (net_amount >= 0),
    notes             NVARCHAR(300) NULL,
    created_at        DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_salary_entries_created DEFAULT SYSDATETIMEOFFSET(),
    updated_at        DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_salary_entries_updated DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_acc_salary_entries_period' AND object_id = OBJECT_ID('dbo.acc_salary_entries'))
    EXEC('CREATE UNIQUE INDEX uq_acc_salary_entries_period ON dbo.acc_salary_entries(lodge_id, employee_id, period)');
GO

IF OBJECT_ID('dbo.acc_salary_advances', 'U') IS NULL
CREATE TABLE dbo.acc_salary_advances (
    id           BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    lodge_id     BIGINT NOT NULL REFERENCES dbo.lodges(id),
    employee_id  BIGINT NOT NULL REFERENCES dbo.acc_employees(id),
    advance_date DATE NOT NULL,
    amount       DECIMAL(12,2) NOT NULL CONSTRAINT ck_acc_salary_advances_amount CHECK (amount > 0),
    reason       NVARCHAR(200) NULL,
    created_by   BIGINT NULL,
    created_at   DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_salary_advances_created DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_acc_salary_advances_employee' AND object_id = OBJECT_ID('dbo.acc_salary_advances'))
    EXEC('CREATE INDEX ix_acc_salary_advances_employee ON dbo.acc_salary_advances(lodge_id, employee_id)');
GO

-- The expense a salary or an advance was booked as.
IF COL_LENGTH('dbo.expenses', 'salary_entry_id') IS NULL
    EXEC('ALTER TABLE dbo.expenses ADD salary_entry_id BIGINT NULL REFERENCES dbo.acc_salary_entries(id)');
GO
IF COL_LENGTH('dbo.expenses', 'salary_advance_id') IS NULL
    EXEC('ALTER TABLE dbo.expenses ADD salary_advance_id BIGINT NULL REFERENCES dbo.acc_salary_advances(id)');
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_expenses_salary_entry' AND object_id = OBJECT_ID('dbo.expenses'))
    EXEC('CREATE UNIQUE INDEX uq_expenses_salary_entry ON dbo.expenses(salary_entry_id) WHERE salary_entry_id IS NOT NULL');
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_expenses_salary_advance' AND object_id = OBJECT_ID('dbo.expenses'))
    EXEC('CREATE UNIQUE INDEX uq_expenses_salary_advance ON dbo.expenses(salary_advance_id) WHERE salary_advance_id IS NOT NULL');
GO

-- account_deletion_requests: what the public /delete-account form stores.
-- Deliberately no lodge_id/user FK — the requester is unauthenticated and the
-- phone is only matched to an account by support when verifying. Rows are
-- kept (not purged) as the record that the request was received and actioned.
IF OBJECT_ID('dbo.account_deletion_requests', 'U') IS NULL
CREATE TABLE dbo.account_deletion_requests (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    reference_code NVARCHAR(16) NOT NULL,
    name           NVARCHAR(120) NOT NULL,
    phone          NVARCHAR(20) NOT NULL,
    email          NVARCHAR(200) NULL,
    reason         NVARCHAR(1000) NULL,
    status         NVARCHAR(12) NOT NULL CONSTRAINT df_account_deletion_status DEFAULT 'PENDING'
                   CONSTRAINT ck_account_deletion_status CHECK (status IN ('PENDING', 'VERIFIED', 'COMPLETED', 'REJECTED')),
    created_at     DATETIMEOFFSET NOT NULL CONSTRAINT df_account_deletion_created DEFAULT SYSDATETIMEOFFSET(),
    handled_at     DATETIMEOFFSET NULL,
    handled_note   NVARCHAR(500) NULL
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_account_deletion_ref' AND object_id = OBJECT_ID('dbo.account_deletion_requests'))
    EXEC('CREATE UNIQUE INDEX uq_account_deletion_ref ON dbo.account_deletion_requests(reference_code)');
GO

-- Some databases ran an earlier 181 that made credit_parties.party_type NOT NULL with no default.
-- The app never sets it, so adding a new credit customer failed there with a 500.
-- Databases without the column are left alone.
-- Remember: the same change must also land in src/config/schema.sql.

IF COL_LENGTH('dbo.credit_parties', 'party_type') IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM sys.default_constraints d
                   JOIN sys.columns c ON c.object_id = d.parent_object_id AND c.column_id = d.parent_column_id
                   WHERE d.parent_object_id = OBJECT_ID('dbo.credit_parties') AND c.name = 'party_type')
    EXEC('ALTER TABLE dbo.credit_parties ADD CONSTRAINT df_credit_parties_type DEFAULT ''PERSON'' FOR party_type');
GO

-- Accounts fixes. Additive only: no existing value changes except the left_date backfill.
-- Remember: the same change must also land in src/config/schema.sql.

-- A manual sale left on credit is collected later: keep when and how the money came in,
-- so it counts on the day it was received and not on the day of the sale.
IF COL_LENGTH('dbo.acc_manual_vouchers', 'paid_date') IS NULL
    EXEC('ALTER TABLE dbo.acc_manual_vouchers ADD paid_date DATE NULL');
IF COL_LENGTH('dbo.acc_manual_vouchers', 'paid_method') IS NULL
    EXEC('ALTER TABLE dbo.acc_manual_vouchers ADD paid_method NVARCHAR(20) NULL');
IF COL_LENGTH('dbo.acc_manual_vouchers', 'paid_reference') IS NULL
    EXEC('ALTER TABLE dbo.acc_manual_vouchers ADD paid_reference NVARCHAR(80) NULL');

-- Earlier versions of an edited voucher, as a JSON array.
IF COL_LENGTH('dbo.acc_manual_vouchers', 'history') IS NULL
    EXEC('ALTER TABLE dbo.acc_manual_vouchers ADD history NVARCHAR(MAX) NULL');

-- When an employee left, so the months they worked keep showing them.
IF COL_LENGTH('dbo.acc_employees', 'left_date') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.acc_employees ADD left_date DATE NULL');
    EXEC('UPDATE dbo.acc_employees SET left_date = CAST(SWITCHOFFSET(updated_at, ''+05:30'') AS DATE) WHERE is_active = 0');
END
GO

-- Accounts controls: recorded money is never altered; corrections get their own
-- dated entry. Additive only.
-- Remember: the same change must also land in src/config/schema.sql.

-- track_balance = 1: this bill's money is reconciled against its total, and if
-- it is voided the money already taken stays in the books. Existing bills get 0
-- (older rules let a voided bill be raised again, so counting its money now
-- would count it twice); every bill from here on gets 1.
IF COL_LENGTH('dbo.invoices', 'track_balance') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.invoices ADD track_balance BIT NOT NULL CONSTRAINT df_invoices_track_old DEFAULT 0');
    EXEC('ALTER TABLE dbo.invoices DROP CONSTRAINT df_invoices_track_old');
    EXEC('ALTER TABLE dbo.invoices ADD CONSTRAINT df_invoices_track DEFAULT 1 FOR track_balance');
END

-- A voided bar bill stays on file; its payments stay in the money books.
IF COL_LENGTH('dbo.bar_bills', 'voided_at') IS NULL
    EXEC('ALTER TABLE dbo.bar_bills ADD voided_at DATETIMEOFFSET NULL, void_reason NVARCHAR(200) NULL');

-- Money paid back to (OUT) or collected from (IN) a guest after a bill was raised.
IF OBJECT_ID('dbo.acc_guest_payments', 'U') IS NULL
    EXEC('CREATE TABLE dbo.acc_guest_payments (
        id          BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        lodge_id    BIGINT NOT NULL REFERENCES dbo.lodges(id),
        invoice_id  BIGINT NULL REFERENCES dbo.invoices(id),
        bar_bill_id BIGINT NULL,
        direction   NVARCHAR(3) NOT NULL CONSTRAINT ck_acc_guest_payments_direction CHECK (direction IN (''IN'', ''OUT'')),
        amount      DECIMAL(12,2) NOT NULL CONSTRAINT ck_acc_guest_payments_amount CHECK (amount > 0),
        method      NVARCHAR(20) NOT NULL,
        reference   NVARCHAR(80) NULL,
        pay_date    DATE NOT NULL,
        note        NVARCHAR(200) NULL,
        created_by  BIGINT NULL,
        created_at  DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_guest_payments_created DEFAULT SYSDATETIMEOFFSET()
    )');

-- Month closing: nothing dated on or before this day can be changed.
IF COL_LENGTH('dbo.lodges', 'books_locked_until') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD books_locked_until DATE NULL');

-- What a deleted expense, income entry or payment said.
IF OBJECT_ID('dbo.acc_deleted_records', 'U') IS NULL
    EXEC('CREATE TABLE dbo.acc_deleted_records (
        id         BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        lodge_id   BIGINT NOT NULL REFERENCES dbo.lodges(id),
        kind       NVARCHAR(20) NOT NULL,
        record_id  BIGINT NOT NULL,
        snapshot   NVARCHAR(MAX) NOT NULL,
        deleted_at DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_deleted_records_at DEFAULT SYSDATETIMEOFFSET()
    )');

-- Payroll: rehire date, earlier salary rates, and settling an advance without salary.
IF COL_LENGTH('dbo.acc_employees', 'rejoined_date') IS NULL
    EXEC('ALTER TABLE dbo.acc_employees ADD rejoined_date DATE NULL, salary_history NVARCHAR(MAX) NULL');

IF COL_LENGTH('dbo.acc_salary_advances', 'settled_amount') IS NULL
    EXEC('ALTER TABLE dbo.acc_salary_advances ADD
        settled_amount DECIMAL(12,2) NOT NULL CONSTRAINT df_acc_salary_advances_settled DEFAULT 0,
        settled_kind NVARCHAR(10) NULL, settled_date DATE NULL, settled_method NVARCHAR(20) NULL');
GO

-- 194_service_laundry_series.sql
--
-- Other-services bills and guest-laundry bills each get a number series of
-- their own, plain 1, 2, 3, apart from the room/stay/event run -- the same way
-- restaurant bills did in 169. invoices.number_series and the per-series
-- unique index already exist; only the counter's allowed types widen. A service
-- or laundry charge added to a room bill stays on that bill and its number.
-- Bills already issued keep the numbers they were printed with (MAIN).
-- schema.sql carries the same change.
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_invoice_series_type')
ALTER TABLE dbo.invoice_series DROP CONSTRAINT ck_invoice_series_type;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_invoice_series_type')
ALTER TABLE dbo.invoice_series ADD CONSTRAINT ck_invoice_series_type
    CHECK (series_type IN ('GST', 'NON_GST', 'ADVANCE', 'FOOD', 'SERVICE', 'LAUNDRY'));
GO

-- See migrations/195_refresh_tokens.sql.
IF OBJECT_ID('dbo.refresh_tokens', 'U') IS NULL
CREATE TABLE dbo.refresh_tokens (
    token_hash  CHAR(64) NOT NULL PRIMARY KEY,
    user_id     BIGINT NOT NULL REFERENCES dbo.users(id) ON DELETE CASCADE,
    expires_at  DATETIMEOFFSET NOT NULL,
    created_at  DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_refresh_tokens_user_id')
CREATE INDEX ix_refresh_tokens_user_id ON dbo.refresh_tokens (user_id);
GO

-- See migrations/196_menu_item_stock.sql.
IF COL_LENGTH('dbo.menu_items', 'track_stock') IS NULL
ALTER TABLE dbo.menu_items ADD track_stock BIT NOT NULL
    CONSTRAINT df_menu_items_track_stock DEFAULT 0;
GO

IF OBJECT_ID('dbo.menu_stock', 'U') IS NULL
CREATE TABLE dbo.menu_stock (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    item_id        BIGINT NOT NULL REFERENCES dbo.menu_items(id),
    portion_label  NVARCHAR(60) NOT NULL DEFAULT '',
    qty            INT NOT NULL DEFAULT 0
        CONSTRAINT ck_menu_stock_qty CHECK (qty >= 0),
    low_qty        INT NOT NULL DEFAULT 0,
    CONSTRAINT uq_menu_stock UNIQUE (item_id, portion_label)
);
GO

IF OBJECT_ID('dbo.menu_stock_movements', 'U') IS NULL
CREATE TABLE dbo.menu_stock_movements (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    stock_id       BIGINT NOT NULL REFERENCES dbo.menu_stock(id),
    change_qty     INT NOT NULL,
    balance_after  INT NOT NULL,
    reason         NVARCHAR(12) NOT NULL
        CONSTRAINT ck_menu_stock_movements_reason CHECK (reason IN ('SALE', 'CANCEL', 'RETURN', 'PURCHASE', 'ADJUSTMENT')),
    order_id       BIGINT NULL,
    note           NVARCHAR(200) NULL,
    created_by     BIGINT NULL REFERENCES dbo.users(id),
    created_at     DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_menu_stock_movements_stock')
CREATE INDEX ix_menu_stock_movements_stock ON dbo.menu_stock_movements (stock_id, id DESC);
GO

IF COL_LENGTH('dbo.food_order_items', 'stock_id') IS NULL
ALTER TABLE dbo.food_order_items ADD stock_id BIGINT NULL;
GO

-- 197_channel_manager.sql
--
-- Aiosell channel manager, inbound side: OTA bookings arrive on a webhook and
-- become ordinary bookings. A lodge's Aiosell hotel code maps to the lodge,
-- each Aiosell room type maps to one of the lodge's room categories, and every
-- delivery is logged (card data stripped) so a repeat is recognised.
-- schema.sql carries the same change.

IF OBJECT_ID('dbo.channel_connections', 'U') IS NULL
CREATE TABLE dbo.channel_connections (
    lodge_id      BIGINT NOT NULL PRIMARY KEY REFERENCES dbo.lodges(id),
    hotel_code    NVARCHAR(100) NOT NULL,
    is_enabled    BIT NOT NULL CONSTRAINT df_channel_connections_enabled DEFAULT 1,
    last_sync_at  DATETIMEOFFSET NULL,
    created_at    DATETIMEOFFSET NOT NULL CONSTRAINT df_channel_connections_created DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_channel_connections_hotel_code UNIQUE (hotel_code)
);
GO

IF OBJECT_ID('dbo.channel_room_maps', 'U') IS NULL
CREATE TABLE dbo.channel_room_maps (
    id                 BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id           BIGINT NOT NULL REFERENCES dbo.lodges(id),
    aiosell_room_code  NVARCHAR(100) NOT NULL,
    category_id        BIGINT NOT NULL REFERENCES dbo.room_categories(id),
    -- Comma-separated Aiosell rate plan codes this room type is sold under; the rate is pushed to each.
    rateplan_codes     NVARCHAR(500) NULL,
    CONSTRAINT uq_channel_room_maps UNIQUE (lodge_id, aiosell_room_code)
);
GO

IF OBJECT_ID('dbo.channel_events', 'U') IS NULL
CREATE TABLE dbo.channel_events (
    id                   BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id             BIGINT NULL REFERENCES dbo.lodges(id),
    hotel_code           NVARCHAR(100) NULL,
    channel              NVARCHAR(50) NULL,
    external_booking_id  NVARCHAR(100) NULL,
    action               NVARCHAR(20) NULL,
    payload              NVARCHAR(MAX) NULL
        CONSTRAINT ck_channel_events_payload CHECK (payload IS NULL OR ISJSON(payload) = 1),
    status               NVARCHAR(20) NOT NULL
        CONSTRAINT ck_channel_events_status CHECK (status IN ('APPLIED', 'IGNORED', 'FAILED', 'NEEDS_ATTENTION')),
    message              NVARCHAR(500) NULL,
    booking_id           BIGINT NULL REFERENCES dbo.bookings(id),
    received_at          DATETIMEOFFSET NOT NULL CONSTRAINT df_channel_events_received DEFAULT SYSDATETIMEOFFSET()
);
GO

-- Date ranges whose stock or price changed and still have to be pushed to Aiosell.
IF OBJECT_ID('dbo.channel_push_queue', 'U') IS NULL
CREATE TABLE dbo.channel_push_queue (
    id          BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id    BIGINT NOT NULL REFERENCES dbo.lodges(id),
    date_from   DATE NOT NULL,
    date_to     DATE NOT NULL,
    created_at  DATETIMEOFFSET NOT NULL CONSTRAINT df_channel_push_queue_created DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_channel_events_lodge_status' AND object_id = OBJECT_ID('dbo.channel_events'))
CREATE INDEX ix_channel_events_lodge_status ON dbo.channel_events (lodge_id, status, id DESC);
GO

IF COL_LENGTH('dbo.bookings', 'source') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD source NVARCHAR(10) NOT NULL CONSTRAINT df_bookings_source DEFAULT ''DIRECT''');
GO
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_bookings_source')
    EXEC('ALTER TABLE dbo.bookings ADD CONSTRAINT ck_bookings_source CHECK (source IN (''DIRECT'', ''OTA''))');
GO
IF COL_LENGTH('dbo.bookings', 'channel') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD channel NVARCHAR(50) NULL, external_booking_id NVARCHAR(100) NULL, cm_booking_id NVARCHAR(100) NULL, pah BIT NULL, ota_commission DECIMAL(10,2) NULL, special_requests NVARCHAR(MAX) NULL');
GO

-- One OTA booking id per channel per lodge: a duplicate delivery cannot make a second stay.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ux_bookings_external' AND object_id = OBJECT_ID('dbo.bookings'))
    EXEC('CREATE UNIQUE INDEX ux_bookings_external ON dbo.bookings (lodge_id, channel, external_booking_id) WHERE external_booking_id IS NOT NULL');
GO

-- 198_ota_followups.sql
--
-- Follow-ups to the Aiosell channel manager (197):
--   * bookings.ota_prepaid_amount: what the guest already paid the OTA, so the
--     bill does not ask for it again. Not an advance: no receipt, not cash the
--     lodge holds (the OTA pays the lodge later, less its commission).
--   * channel_connections.last_error / last_error_at / last_error_count: why the
--     last push to Aiosell failed, shown on the Online bookings tab.
--   * channel_events can be marked RESOLVED once the desk has dealt with it.
-- schema.sql carries the same change.

IF COL_LENGTH('dbo.bookings', 'ota_prepaid_amount') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD ota_prepaid_amount DECIMAL(10,2) NULL');
GO

IF COL_LENGTH('dbo.channel_connections', 'last_error') IS NULL
    EXEC('ALTER TABLE dbo.channel_connections ADD last_error NVARCHAR(500) NULL, last_error_at DATETIMEOFFSET NULL, error_count INT NOT NULL CONSTRAINT df_channel_connections_errors DEFAULT 0');
GO

IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_channel_events_status')
    EXEC('ALTER TABLE dbo.channel_events DROP CONSTRAINT ck_channel_events_status');
GO
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_channel_events_status')
    EXEC('ALTER TABLE dbo.channel_events ADD CONSTRAINT ck_channel_events_status CHECK (status IN (''APPLIED'', ''IGNORED'', ''FAILED'', ''NEEDS_ATTENTION'', ''RESOLVED''))');
GO

-- 199_channel_manager_switch.sql
--
-- Online bookings (Aiosell) become an add-on that Vengurla Tech switches on per
-- property, like the AI ID scan: it lives in dbo.lodge_settings, OFF by default,
-- so no existing lodge gets it until someone turns it on. A property that has
-- it off is skipped by the webhook, the push and the catch-up. Turning it off
-- keeps the connection, the room map and the history.
-- schema.sql carries the same change.

IF COL_LENGTH('dbo.lodge_settings', 'channel_manager') IS NULL
    EXEC('ALTER TABLE dbo.lodge_settings ADD channel_manager BIT NOT NULL CONSTRAINT df_lodge_settings_channel_manager DEFAULT 0');
GO

-- A lodge that was already connected before this switch existed keeps working.
INSERT INTO dbo.lodge_settings (lodge_id)
SELECT c.lodge_id FROM dbo.channel_connections c
WHERE NOT EXISTS (SELECT 1 FROM dbo.lodge_settings s WHERE s.lodge_id = c.lodge_id);
GO
UPDATE s SET channel_manager = 1
FROM dbo.lodge_settings s JOIN dbo.channel_connections c ON c.lodge_id = s.lodge_id
WHERE c.is_enabled = 1 AND s.channel_manager = 0;
GO

-- 201_ota_booking_details.sql
--
-- What an online platform sends with a booking that was being thrown away: the
-- meal plan the rate plan carries (breakfast or not), the guest's email and
-- address, when it was booked, and the tax figures the platform reported.
-- Kept as sent. Nothing here is used to price or bill the stay.
-- schema.sql carries the same change.

IF COL_LENGTH('dbo.bookings', 'meal_plan') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD meal_plan NVARCHAR(10) NULL, guest_email NVARCHAR(200) NULL, guest_address NVARCHAR(500) NULL, ota_booked_on NVARCHAR(30) NULL, ota_tax DECIMAL(10,2) NULL, ota_tcs DECIMAL(10,2) NULL, ota_tds DECIMAL(10,2) NULL');
GO

-- 202_device_tokens.sql
--
-- FCM registration tokens, one row per installed app. A token belongs to the
-- device, so signing in as someone else on the same phone re-points the row
-- (unique on token) rather than adding a second one.
-- schema.sql carries the same change.

IF OBJECT_ID('dbo.device_tokens', 'U') IS NULL
    EXEC('CREATE TABLE dbo.device_tokens (
        id          BIGINT IDENTITY(1,1) PRIMARY KEY,
        lodge_id    BIGINT NOT NULL REFERENCES dbo.lodges(id),
        user_id     BIGINT NOT NULL REFERENCES dbo.users(id),
        token       NVARCHAR(512) NOT NULL,
        platform    NVARCHAR(10) NOT NULL,
        updated_at  DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
        CONSTRAINT uq_device_tokens_token UNIQUE (token)
    );
    CREATE INDEX ix_device_tokens_lodge ON dbo.device_tokens (lodge_id);');
GO

-- 203_ota_payouts.sql
--
-- When a platform pays the property for a stay the guest paid online: how much
-- arrived (net of commission and tax), when and how. One payout per booking; a
-- single bank transfer covering several is the same date and reference on each.
-- schema.sql carries the same change.

IF COL_LENGTH('dbo.bookings', 'ota_payout_amount') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD ota_payout_amount DECIMAL(10,2) NULL, ota_payout_date DATE NULL, ota_payout_method NVARCHAR(20) NULL, ota_payout_reference NVARCHAR(80) NULL');
GO

IF OBJECT_ID('dbo.food_cancel_log', 'U') IS NULL
CREATE TABLE dbo.food_cancel_log (
    id              BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id        BIGINT NOT NULL REFERENCES dbo.lodges(id),
    order_id        BIGINT NOT NULL REFERENCES dbo.food_orders(id),
    order_number    INT NOT NULL,
    where_label     NVARCHAR(60) NOT NULL,
    menu_item_id    BIGINT NULL,
    portion_id      BIGINT NULL,
    item_name       NVARCHAR(150) NOT NULL,
    quantity        INT NOT NULL,
    amount          DECIMAL(10,2) NOT NULL,
    kind            NVARCHAR(10) NOT NULL,
    stage           NVARCHAR(10) NOT NULL,
    stock_used      BIT NOT NULL DEFAULT 0,
    reason          NVARCHAR(200) NULL,
    cancelled_by    BIGINT NULL REFERENCES dbo.users(id),
    cancelled_at    DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    outcome         NVARCHAR(20) NULL,
    outcome_note    NVARCHAR(200) NULL,
    outcome_order   INT NULL,
    settled_by      BIGINT NULL REFERENCES dbo.users(id),
    settled_at      DATETIMEOFFSET NULL
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_food_cancel_log_lodge' AND object_id = OBJECT_ID('dbo.food_cancel_log'))
CREATE INDEX ix_food_cancel_log_lodge ON dbo.food_cancel_log(lodge_id, cancelled_at);
GO

IF COL_LENGTH('dbo.dining_tables', 'pos_x') IS NULL
    EXEC('ALTER TABLE dbo.dining_tables ADD pos_x INT NULL, pos_y INT NULL');
GO

-- 206_ledger_docs.sql
--
-- "Ledgers & accounts": a standalone double-entry voucher book. Only the raw
-- vouchers (kind 'voucher') and the cash/bank setup (kind 'config') are stored,
-- as JSON; every ledger is recomputed from them in the browser.
-- schema.sql carries the same change.

IF OBJECT_ID('dbo.ledger_docs', 'U') IS NULL
CREATE TABLE dbo.ledger_docs (
    lodge_id   BIGINT NOT NULL REFERENCES dbo.lodges(id),
    kind       NVARCHAR(10) NOT NULL,
    doc_id     NVARCHAR(40) NOT NULL,
    data       NVARCHAR(MAX) NOT NULL,
    updated_at DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT pk_ledger_docs PRIMARY KEY (lodge_id, kind, doc_id)
);
GO
