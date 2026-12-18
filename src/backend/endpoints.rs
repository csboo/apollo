use super::models::*;
use dioxus::fullstack::{CborEncoding, SetCookie, SetHeader, Streaming};
use dioxus::prelude::*;
#[cfg(feature = "server")]
use {
    super::logic::*,
    argon2::{Argon2, PasswordVerifier},
    dioxus::fullstack::{Cookie, TypedHeader},
    subtle::ConstantTimeEq,
    uuid::Uuid,
    zeroize::Zeroize,
};

#[get("/api/event_title")]
pub async fn event_title() -> Result<String> {
    Ok(EVENT_TITLE.clone()?)
}

#[get("/api/files_link")]
pub async fn files_link() -> Result<String> {
    match FILES_LINK.clone() {
        None => HttpError::not_found("a fájlrendszer link nem lett beállítva")?,
        Some(value) => Ok(value),
    }
}

#[get("/api/contestant_ready")]
pub async fn contestant_ready() -> Result<String, HttpError> {
    check_admin_pwd()?;
    Ok(String::from(
        "a kiszolgáló készen áll versenyzők fogadására",
    ))
}

/// streams current progress of the teams and existing puzzles with their values
#[get("/api/state")]
pub async fn state_stream() -> Result<Streaming<(TeamsState, PuzzlesExisting), CborEncoding>> {
    check_admin_pwd()?;
    Ok(Streaming::spawn(|tx| async move {
        while tx.unbounded_send(get_game_state().await).is_ok() {
            tokio::time::sleep(tokio::time::Duration::from_secs(5)).await;
        }
    }))
}

/// returns username if valid
#[get("/api/auth_state", cookies: TypedHeader<Cookie>)]
pub async fn auth_state() -> Result<String, HttpError> {
    check_admin_pwd()?;
    let uuid = extract_sid_cookie(cookies).await?;
    let username = USER_IDS
        .read()
        .await
        .get(&uuid)
        .or_not_found("nincs ezzel az azonosítóval csapat")?
        .clone();
    Ok(username)
}

/// join the competition as a contestant team
///
/// - got `sid` cookie
///   - valid => forbidden
///   - invalid => goto #no-sid-cookie
/// - no `sid` cookie
///   - `username`'s session is taken => forbidden
///   - otherwise => allowed, preserve progress if any
///
/// We'll return a `SetCookie` header if the login is successful.
///
/// This will set a cookie in the user's browser that can be used for subsequent authenticated requests.
#[post("/api/join", cookies: TypedHeader<Cookie>)]
pub async fn join(username: String) -> Result<SetHeader<SetCookie>, HttpError> {
    check_admin_pwd()?;
    if let Ok(sent_uuid) = extract_sid_cookie(cookies).await
        && USER_IDS.read().await.contains_key(&sent_uuid)
    {
        return HttpError::forbidden("már be vagy lépve");
    }

    // whether someone's currently logged in to this account: `USER_IDS` contains `username`
    (!USER_IDS.read().await.values().any(|u| u == &username)).or_forbidden("foglalt munkamenet")?;

    // brand new team
    if !TEAMS.read().await.contains_key(&username) {
        _ = TEAMS
            .write()
            .await
            .insert(username.clone(), SolvedPuzzles::new());
    }
    // allowed to log in, but don't reset progress

    let uuid = Uuid::new_v4();
    _ = USER_IDS.write().await.insert(uuid, username);

    #[cfg(feature = "server_state_save")]
    tokio::spawn(state_save::save_state());

    SetHeader::new(format!("sid={uuid};HttpOnly;Secure;SameSite=Strict"))
        .or_internal_server_error("valahogy érvénytelen munkamenet-azonosító sütit generáltunk...")
}

/// log out of the competition,
/// `wipe_progress` if requested,
/// otherwise preserve team progress for future relogins
///
/// returns empty, expired `sid` `SetCookie` header => browser deletes the valid one => user's now deauthed
#[post("/api/logout", cookies: TypedHeader<Cookie>)]
pub async fn logout(wipe_progress: Option<bool>) -> Result<SetHeader<SetCookie>, HttpError> {
    check_admin_pwd()?;
    let uuid = extract_sid_cookie(cookies).await?;

    if wipe_progress.is_some_and(|sure| sure) {
        let username = USER_IDS
            .read()
            .await
            .get(&uuid)
            .or_not_found("nincs előrehaladás, így nem töröljük azt")?
            .clone();
        info!("a {username:?} csapat előrelhaladása törlésre kerül");
        _ = TEAMS.write().await.remove(&username);
    }

    _ = USER_IDS
        .write()
        .await
        .remove(&uuid)
        .or_not_found("nincs ilyen munkamenet, nem léptetünk ki")?;

    #[cfg(feature = "server_state_save")]
    tokio::spawn(state_save::save_state());

    // this makes the client invalidate the actual sid cookie
    SetHeader::new("sid=;Expires=Thu, 01 Jan 1970 00:00:00 GMT")
        .or_internal_server_error("valahogy érvénytelen munkamenet-azonosító sütit generáltunk...")
}

/// check whether necessary admin credential criteria are met
#[post("/api/admin_auth_state")]
pub async fn admin_auth_state(mut password: String) -> Result<String, HttpError> {
    // submitting as admin
    let hashed_key = check_admin_pwd()?;

    let mut verify_hash = vec![0u8; 32];
    Argon2::default()
        .hash_password_into(password.as_bytes(), &*SALT, &mut verify_hash)
        .inspect_err(|e| error!("nem sikerült azonosítani a jelszót: {e}"))
        .or_internal_server_error("nem sikerült azonosítani a jelszót")?;
    password.zeroize();

    let pwd_matches = bool::from(verify_hash.as_slice().ct_eq(hashed_key.as_slice()));
    pwd_matches.or_unauthorized("érvénytelen jelszó")?;

    Ok(String::from("sikeres rendszergazdai bejelentkezés"))
}

/// before this, no solution can be set, no state will be loaded
/// NOTE: might take a while, as it hashes the `password` and loads the state
/// NOTE: use https
#[post("/api/set_admin_password")]
pub async fn set_passwd(init_password: String, mut password: String) -> Result<String, HttpError> {
    INIT_PWD
        .eq(&init_password)
        .or_forbidden("érvénytelen beállítási jelszó")?;

    check_admin_pwd()
        .is_err()
        .or_forbidden("már be van állítva a mesterjelszó")?;

    let mut hashed_key = vec![0u8; 32];
    Argon2::default() // NOTE: using `hash_password_into` as password will be used as crypto key for state saving
        .hash_password_into(password.as_bytes(), &*SALT, &mut hashed_key)
        .inspect_err(|e| error!("nem sikerült hasítani a jelszót: {e}"))
        .or_internal_server_error("nem sikerült hasítani a jelszót")?;

    #[cfg(feature = "server_state_save")]
    if let Err(err) = state_save::load_state(password.as_bytes()).await {
        return HttpError::internal_server_error(format!(
            "nem sikerült betölteni az állapotot: {err}"
        ));
    }
    password.zeroize();

    _ = HASHED_PWD.set(hashed_key); // NOTE: safe to ignore, as `is_none`, see above

    Ok(String::from(
        "sikeresen beállítottuk a mesterjelszót, kezdődhet a játék!",
    ))
}

/// set `puzzle_solutions` with `ADMIN_PASSWORD`
///
/// NOTE: if any of the solutions is incorrect, none will be saved
#[post("/api/set_solution")]
pub async fn set_solution(
    mut puzzle_solutions: PuzzleSolutions,
    password: String,
) -> Result<String, HttpError> {
    // submitting as admin
    admin_auth_state(password).await?;

    let puzzles_lock = PUZZLES.read().await;
    puzzle_solutions
        .keys()
        .any(|new_k| !puzzles_lock.contains_key(new_k))
        .or_forbidden("legalább egy feladat már be van állítva")?;
    drop(puzzles_lock);

    for puzzle in puzzle_solutions.values_mut() {
        let solution_hash = hash_puzzle_solution(&puzzle.solution)?;
        puzzle.solution.zeroize();
        puzzle.solution = solution_hash;
    }

    PUZZLES.write().await.extend(puzzle_solutions);

    #[cfg(feature = "server_state_save")]
    tokio::spawn(state_save::save_state());

    Ok(String::from(
        "sikeresen beállítottuk az összes feladat megoldását és értékét",
    ))
}

/// submit a solution as a team
///
/// We'll use the `TypedHeader` extractor on the server to get the cookie from the request.
#[post("/api/submit", cookies: TypedHeader<Cookie>)]
pub async fn submit_solution(
    puzzle_id: PuzzleId,
    mut solution: PuzzleSolution,
) -> Result<String, HttpError> {
    check_admin_pwd()?;
    let uuid = extract_sid_cookie(cookies).await?;
    let username = USER_IDS
        .read()
        .await
        .get(&uuid)
        .or_not_found("nincs ezzel az azonosítóval csapat")?
        .clone(); // PERF: rather clone than lock

    let is_solution_valid = {
        let puzzle = PUZZLES
            .read()
            .await
            .get(&puzzle_id)
            .or_not_found("nincs ezzel az azonosítóval feladat")?
            .clone(); // PERF: verification is relatively slow, clone instead of locking
        (!TEAMS
            .read()
            .await
            .get(&username)
            .or_internal_server_error("nincs ehhez a csapatnévhez előrehaladás rendelve")?
            .contains(&puzzle_id)) // not contains
        .or_forbidden("ezt a feladatot már megoldottad")?;

        let parsed_hash = argon2::PasswordHash::new(&puzzle.solution)
            .inspect_err(|e| error!("nem sikerült elemezni a tárolt feladatmegoldást: {e}"))
            .or_internal_server_error("nem sikerült ellenőrizni a feladatmegoldást")?;
        match Argon2::default().verify_password(solution.as_bytes(), &parsed_hash) {
            Ok(()) => true,
            Err(argon2::password_hash::Error::PasswordInvalid) => false,
            Err(e) => {
                error!("nem sikerült ellenőrizni a feladatmegoldást: {e}");
                HttpError::internal_server_error("nem sikerült ellenőrizni a feladatmegoldást")?
            }
        }
    };
    solution.zeroize();
    is_solution_valid.or_forbidden("érvénytelen megoldás ehhez a feladathoz")?;

    TEAMS
        .write()
        .await
        .get_mut(&username)
        .or_internal_server_error("nincs ehhez a csapatnévhez előrehaladás rendelve")?
        .insert(puzzle_id);

    #[cfg(feature = "server_state_save")]
    tokio::spawn(state_save::save_state());

    Ok(String::from("hurrá, sikeresen elmentettük a megoldásod!"))
}
