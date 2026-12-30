ALTER TABLE atelier_rls.affectations
    ENABLE ROW LEVEL SECURITY;

CREATE POLICY affectation_personnelle
    ON atelier_rls.affectations
    FOR SELECT
    TO rls_commercial
    USING (
        utilisateur = current_user
    );

ALTER TABLE atelier_rls.clients
    ENABLE ROW LEVEL SECURITY;

CREATE POLICY clients_lecture_agence
    ON atelier_rls.clients
    FOR SELECT
    TO rls_commercial
    USING (
        EXISTS (
            SELECT 1
            FROM atelier_rls.affectations AS a
            WHERE a.utilisateur = current_user
              AND a.agence_id = clients.agence_id
        )
    );

CREATE POLICY clients_insertion_agence
    ON atelier_rls.clients
    FOR INSERT
    TO rls_commercial
    WITH CHECK (
        EXISTS (
            SELECT 1
            FROM atelier_rls.affectations AS a
            WHERE a.utilisateur = current_user
              AND a.agence_id = clients.agence_id
        )
    );

CREATE POLICY clients_modification_agence
    ON atelier_rls.clients
    FOR UPDATE
    TO rls_commercial
    USING (
        EXISTS (
            SELECT 1
            FROM atelier_rls.affectations AS a
            WHERE a.utilisateur = current_user
              AND a.agence_id = clients.agence_id
        )
    )
    WITH CHECK (
        EXISTS (
            SELECT 1
            FROM atelier_rls.affectations AS a
            WHERE a.utilisateur = current_user
              AND a.agence_id = clients.agence_id
        )
    );
