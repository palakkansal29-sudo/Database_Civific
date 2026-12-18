
USE citycare_db;

-- ==========================================
-- PART 1: DATABASE AND TABLE VERIFICATION
-- ==========================================

SHOW TABLES;

SELECT User_ID, User_Name, Role
FROM `User`;

SELECT *
FROM Department;

SELECT *
FROM Priority_Level;

SELECT Request_ID, User_ID, Department_ID, Priority, Created_Date
FROM Service_Request;

SELECT History_ID, Request_ID, Staff_ID, Status, Updated_Date
FROM Request_History;

SELECT *
FROM Request_Current;


-- ==========================================
-- PART 2: CURSOR 1 - PENDING REQUESTS
-- ==========================================

DROP PROCEDURE IF EXISTS sp_pending_requests;

DELIMITER $$

CREATE PROCEDURE sp_pending_requests()
BEGIN
    DECLARE v_done INT DEFAULT 0;
    DECLARE v_request_id INT;
    DECLARE v_subject VARCHAR(255);

    DECLARE cur CURSOR FOR
        SELECT Request_ID, Subject
        FROM Request_Current
        WHERE Status <> 'Completed'
        ORDER BY Created_Date;

    DECLARE CONTINUE HANDLER FOR NOT FOUND
        SET v_done = 1;

    DROP TEMPORARY TABLE IF EXISTS tmp_pending_requests;

    CREATE TEMPORARY TABLE tmp_pending_requests (
        Request_ID INT,
        Subject VARCHAR(255)
    );

    OPEN cur;

    read_loop: LOOP

        FETCH cur INTO v_request_id, v_subject;

        IF v_done = 1 THEN
            LEAVE read_loop;
        END IF;

        INSERT INTO tmp_pending_requests
        VALUES (v_request_id, v_subject);

    END LOOP;

    CLOSE cur;

    SELECT *
    FROM tmp_pending_requests;

END$$

DELIMITER ;

SHOW PROCEDURE STATUS
WHERE Db = 'citycare_db'
AND Name = 'sp_pending_requests';

CALL sp_pending_requests();


-- ==========================================
-- PART 3: CURSOR 2 - DEPARTMENT SUMMARY
-- ==========================================

DROP PROCEDURE IF EXISTS sp_department_summary;

DELIMITER $$

CREATE PROCEDURE sp_department_summary()
BEGIN
    DECLARE v_done INT DEFAULT 0;
    DECLARE v_dept_id INT;
    DECLARE v_dept_name VARCHAR(100);
    DECLARE v_total INT;

    DECLARE cur CURSOR FOR
        SELECT Department_ID, Department_Name
        FROM Department
        ORDER BY Department_ID;

    DECLARE CONTINUE HANDLER FOR NOT FOUND
        SET v_done = 1;

    DROP TEMPORARY TABLE IF EXISTS tmp_department_summary;

    CREATE TEMPORARY TABLE tmp_department_summary (
        Department_ID INT,
        Department_Name VARCHAR(100),
        Total_Requests INT
    );

    OPEN cur;

    read_loop: LOOP

        FETCH cur INTO v_dept_id, v_dept_name;

        IF v_done = 1 THEN
            LEAVE read_loop;
        END IF;

        SELECT COUNT(*)
        INTO v_total
        FROM Service_Request
        WHERE Department_ID = v_dept_id;

        INSERT INTO tmp_department_summary
        VALUES (v_dept_id, v_dept_name, v_total);

    END LOOP;

    CLOSE cur;

    SELECT *
    FROM tmp_department_summary;

END$$

DELIMITER ;

SHOW PROCEDURE STATUS
WHERE Db = 'citycare_db'
AND Name = 'sp_department_summary';

CALL sp_department_summary();


-- ==========================================
-- PART 4: FUNCTION 1 - REQUEST VOTE COUNT
-- ==========================================

DROP FUNCTION IF EXISTS fn_request_vote_count;

DELIMITER $$

CREATE FUNCTION fn_request_vote_count(p_request_id INT)
RETURNS INT
READS SQL DATA
BEGIN

    DECLARE v_total INT DEFAULT 0;

    SELECT COUNT(*)
    INTO v_total
    FROM Request_Vote
    WHERE Request_ID = p_request_id;

    RETURN v_total;

END$$

DELIMITER ;

SHOW FUNCTION STATUS
WHERE Db = 'citycare_db'
AND Name = 'fn_request_vote_count';

SELECT
    fn_request_vote_count(1) AS Request_1_Votes,
    fn_request_vote_count(2) AS Request_2_Votes;


-- ==========================================
-- PART 5: FUNCTION 2 - REQUEST AGE
-- ==========================================

DROP FUNCTION IF EXISTS fn_request_age;

DELIMITER $$

CREATE FUNCTION fn_request_age(p_request_id INT)
RETURNS INT
READS SQL DATA
BEGIN

    DECLARE v_date DATETIME DEFAULT NULL;

    DECLARE CONTINUE HANDLER FOR NOT FOUND
        SET v_date = NULL;

    SELECT Created_Date
    INTO v_date
    FROM Service_Request
    WHERE Request_ID = p_request_id;

    IF v_date IS NULL THEN
        RETURN NULL;
    END IF;

    RETURN DATEDIFF(CURDATE(), DATE(v_date));

END$$

DELIMITER ;

SHOW FUNCTION STATUS
WHERE Db = 'citycare_db'
AND Name = 'fn_request_age';

SELECT
    Request_ID,
    fn_request_age(Request_ID) AS Request_Age_Days
FROM Service_Request
ORDER BY Request_ID;


-- ==========================================
-- PART 6: TRIGGER 1 - STAFF VALIDATION
-- ==========================================

DROP TRIGGER IF EXISTS trg_validate_staff;

DELIMITER $$

CREATE TRIGGER trg_validate_staff
BEFORE INSERT ON Request_History
FOR EACH ROW
BEGIN

    IF NOT EXISTS (
        SELECT 1
        FROM `User`
        WHERE User_ID = NEW.Staff_ID
          AND Role = 'Staff'
    ) THEN

        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT =
            'Only registered staff can update service requests';

    END IF;

END$$

DELIMITER ;

SHOW TRIGGERS FROM citycare_db;

DESCRIBE Service_Request;

DESCRIBE Request_History;

DESCRIBE Activity_Log;


-- TRIGGER 2 - ACTIVITY LOG

DROP TRIGGER IF EXISTS trg_log_request_update;

DELIMITER $$

CREATE TRIGGER trg_log_request_update
AFTER INSERT ON Request_History
FOR EACH ROW
BEGIN

    INSERT INTO Activity_Log
        (User_ID, Request_ID, Activity)
    VALUES
        (
            NEW.Staff_ID,
            NEW.Request_ID,
            CONCAT('Request status changed to ', NEW.Status)
        );

END$$

DELIMITER ;


-- PROCEDURE 1 - ADD SERVICE REQUEST

DROP PROCEDURE IF EXISTS sp_add_request;

DELIMITER $$

CREATE PROCEDURE sp_add_request(
    IN p_user_id INT,
    IN p_dept_id INT,
    IN p_subject VARCHAR(120),
    IN p_details VARCHAR(500),
    IN p_priority VARCHAR(20),
    IN p_address VARCHAR(200)
)
BEGIN
    DECLARE v_request_id INT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    INSERT INTO Service_Request
        (User_ID, Department_ID, Subject, Details,
         Priority, Address)
    VALUES
        (p_user_id, p_dept_id, p_subject,
         p_details, p_priority, p_address);

    SET v_request_id = LAST_INSERT_ID();

    COMMIT;

    SELECT
        'Service request added successfully' AS Message,
        v_request_id AS Request_ID;

END$$

DELIMITER ;


-- PROCEDURE 2 - UPDATE REQUEST STATUS

DROP PROCEDURE IF EXISTS sp_change_request_status;

DELIMITER $$

CREATE PROCEDURE sp_change_request_status(
    IN p_request_id INT,
    IN p_staff_id INT,
    IN p_status VARCHAR(30),
    IN p_remarks VARCHAR(500)
)
BEGIN
    DECLARE v_history_id INT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    INSERT INTO Request_History
        (Request_ID, Staff_ID, Status, Remarks)
    VALUES
        (p_request_id, p_staff_id, p_status, p_remarks);

    SET v_history_id = LAST_INSERT_ID();

    COMMIT;

    SELECT
        'Request status updated successfully' AS Message,
        v_history_id AS History_ID;

END$$

DELIMITER ;


-- ==========================================
-- PART 7: TESTING PROCEDURES AND TRIGGERS
-- ==========================================

CALL sp_add_request(
    1,
    2,
    'Water Leakage',
    'Water pipeline is leaking near our street.',
    'High',
    'Near City Park'
);

CALL sp_change_request_status(
    3,
    2,
    'In Progress',
    'Staff inspected the location.'
);

SELECT User_ID
FROM `User`
WHERE Role = 'Staff'
LIMIT 1;

SELECT *
FROM Activity_Log
WHERE Request_ID = 3;

-- TEST INVALID STAFF ID

INSERT INTO Request_History
(Request_ID, Staff_ID, Status, Remarks)
VALUES
(3, 1, 'Completed', 'Testing invalid staff ID');
